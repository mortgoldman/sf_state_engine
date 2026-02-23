/**
 * GTSE_LoadTest
 * Batch processing tests via GTSE_ProcessBatch.
 *
 * Salesforce test context restrictions:
 *  1. Iterable-based batches allow only one chunk execution per test method.
 *     Tests use LOAD=200 so the entire list is one chunk.
 *  2. Database.executeBatch() serialises the batch object — the caller's job
 *     reference is never updated. All assertions are database queries, not
 *     job.successCount etc.
 *
 * Governor profile test calls the engine directly on 200 records to give a
 * measurable, repeatable O(1)-per-chunk proof without needing batch stat fields.
 *
 * True async 10k volume run (outside test context):
 *   sf apex run --file scripts/load_10k.apex --target-org gtse-dev2
 */
@IsTest
private class GTSE_LoadTest {

    private static final Integer LOAD          = 200;
    private static final Integer VALID_COUNT   = 150;
    private static final Integer INVALID_COUNT = 50;

    @TestSetup
    static void makeData() {
        List<Contracted_Charge_Serial__c> all = new List<Contracted_Charge_Serial__c>();
        for (Integer i = 0; i < LOAD; i++) {
            all.add(new Contracted_Charge_Serial__c(
                Base_State__c           = 'Active',
                Operational_Substate__c = 'None'
            ));
        }
        insert all;
    }

    // ── Test 1: 200 valid transitions through the batch wrapper ───────────────

    @IsTest
    static void test_Batch200_ValidTransitions() {
        List<Contracted_Charge_Serial__c> ccsRecords = [
            SELECT Id FROM Contracted_Charge_Serial__c LIMIT :LOAD
        ];
        System.assertEquals(LOAD, ccsRecords.size(), 'Expected setup records');

        List<GTSE_EventDTO> events = new List<GTSE_EventDTO>();
        for (Contracted_Charge_Serial__c ccs : ccsRecords) {
            events.add(new GTSE_EventDTO(ccs.Id, 'Ordering', 'ORDER_CANCEL_NO_REMOVAL', null));
        }

        Test.startTest();
        Id jobId = Database.executeBatch(new GTSE_ProcessBatch(events), LOAD);
        Test.stopTest();

        AsyncApexJob apexJob = [
            SELECT Status, NumberOfErrors, TotalJobItems
            FROM AsyncApexJob WHERE Id = :jobId
        ];
        System.assertEquals('Completed', apexJob.Status,        'Batch should complete');
        System.assertEquals(0,           apexJob.NumberOfErrors,'No chunk errors');
        System.assertEquals(1,           apexJob.TotalJobItems, 'Expected 1 chunk');

        Integer terminatedCount = [
            SELECT COUNT() FROM Contracted_Charge_Serial__c
            WHERE Base_State__c = 'Terminated' AND Operational_Substate__c = 'None'
        ];
        System.assertEquals(LOAD, terminatedCount, 'All CCS should be Terminated/None');

        Integer logCount = [SELECT COUNT() FROM State_Transition_Log__c];
        System.assertEquals(LOAD, logCount, 'Expected one audit log per event');

        Integer withCounter = [
            SELECT COUNT() FROM Contracted_Charge_Serial__c WHERE Transition_Count__c = 1
        ];
        System.assertEquals(LOAD, withCounter, 'Transition_Count__c should be 1 on every record');

        Integer withCancelDate = [
            SELECT COUNT() FROM Contracted_Charge_Serial__c WHERE Cancel_Date__c != null
        ];
        System.assertEquals(LOAD, withCancelDate, 'Cancel_Date__c should be set on every record');
    }

    // ── Test 2: 150 valid + 50 invalid through the batch wrapper ─────────────

    @IsTest
    static void test_Batch200_MixedValidInvalid() {
        List<Contracted_Charge_Serial__c> ccsRecords = [
            SELECT Id FROM Contracted_Charge_Serial__c LIMIT :LOAD
        ];

        List<GTSE_EventDTO> events = new List<GTSE_EventDTO>();
        for (Integer i = 0; i < VALID_COUNT; i++) {
            events.add(new GTSE_EventDTO(ccsRecords[i].Id, 'Ordering', 'ORDER_SWAP', null));
        }
        // PROV_REMOVAL_COMPLETED on Active/None = no matching rule → invalid
        for (Integer i = VALID_COUNT; i < LOAD; i++) {
            events.add(new GTSE_EventDTO(
                ccsRecords[i].Id, 'Provisioning', 'PROV_REMOVAL_COMPLETED', null
            ));
        }

        Test.startTest();
        Id jobId = Database.executeBatch(new GTSE_ProcessBatch(events), LOAD);
        Test.stopTest();

        AsyncApexJob apexJob = [
            SELECT Status, NumberOfErrors FROM AsyncApexJob WHERE Id = :jobId
        ];
        System.assertEquals('Completed', apexJob.Status,        'Batch should complete');
        System.assertEquals(0,           apexJob.NumberOfErrors,'No chunk errors');

        // 150 valid → Active/Pending_Swap; 50 invalid → still Active/None
        Integer swappedCount = [
            SELECT COUNT() FROM Contracted_Charge_Serial__c
            WHERE Operational_Substate__c = 'Pending_Swap'
        ];
        System.assertEquals(VALID_COUNT, swappedCount, '150 CCS should be in Pending_Swap');

        Integer unchanged = [
            SELECT COUNT() FROM Contracted_Charge_Serial__c
            WHERE Base_State__c = 'Active' AND Operational_Substate__c = 'None'
        ];
        System.assertEquals(INVALID_COUNT, unchanged, '50 invalid CCS should remain Active/None');

        Integer crCount = [
            SELECT COUNT() FROM Conflict_Resolution__c WHERE Conflict_Type__c = 'Invalid_Transition'
        ];
        System.assertEquals(INVALID_COUNT, crCount, 'Expected 50 Invalid_Transition conflict records');
    }

    // ── Test 3: Governor profile — O(1) per 200-record chunk ──────────────────
    // Calls the engine directly to measure SOQL/DML/CPU on a single chunk.
    // Proves that per-chunk cost stays flat; extrapolates to 50 chunks = 10k records.

    @IsTest
    static void test_GovernorProfile_200Records() {
        List<Contracted_Charge_Serial__c> ccsRecords = [
            SELECT Id FROM Contracted_Charge_Serial__c LIMIT :LOAD
        ];

        List<GTSE_EventDTO> events = new List<GTSE_EventDTO>();
        for (Contracted_Charge_Serial__c ccs : ccsRecords) {
            events.add(new GTSE_EventDTO(ccs.Id, 'Ordering', 'ORDER_BUYOUT', null));
        }

        Integer soqlBefore = Limits.getQueries();
        Integer dmlBefore  = Limits.getDmlStatements();
        Integer cpuBefore  = Limits.getCpuTime();

        Test.startTest();
        List<GTSE_Engine.ResultDTO> results = GTSE_Engine.processEvents(events);
        Test.stopTest();

        Integer soqlUsed = Limits.getQueries()       - soqlBefore;
        Integer dmlUsed  = Limits.getDmlStatements() - dmlBefore;
        Integer cpuUsed  = Limits.getCpuTime()       - cpuBefore;

        System.assertEquals(LOAD, results.size(), 'Expected a result per event');
        for (GTSE_Engine.ResultDTO r : results) {
            System.assert(r.success, 'Buyout should succeed: ' + r.errorMessage);
        }

        // Per-chunk cost must be a small constant fraction of governor limits.
        // If this holds for 200 records, it holds for every 200-record batch chunk.
        System.assert(soqlUsed < Limits.getLimitQueries()       / 10,
            'SOQL used=' + soqlUsed       + ', limit=' + Limits.getLimitQueries());
        System.assert(dmlUsed  < Limits.getLimitDmlStatements() / 10,
            'DML used='  + dmlUsed        + ', limit=' + Limits.getLimitDmlStatements());
        System.assert(cpuUsed  < Limits.getLimitCpuTime()       / 2,
            'CPU used='  + cpuUsed + 'ms, limit=' + Limits.getLimitCpuTime() + 'ms');
    }
}
