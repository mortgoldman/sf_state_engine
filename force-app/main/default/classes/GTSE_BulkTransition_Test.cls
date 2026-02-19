/**
 * GTSE_BulkTransition_Test
 * Volume tests — validates the engine handles 200 records in a single transaction
 * within Salesforce governor limits (SOQL, DML, CPU).
 */
@IsTest
private class GTSE_BulkTransition_Test {

    private static final Integer TOTAL        = 200;
    private static final Integer VALID_COUNT  = 150;
    private static final Integer INVALID_COUNT = 50;

    // ── Helper: build a list of CCS in Active/None ────────────────────────────

    private static List<Contracted_Charge_Serial__c> createActiveCCSRecords(Integer count) {
        List<Contracted_Charge_Serial__c> records = new List<Contracted_Charge_Serial__c>();
        for (Integer i = 0; i < count; i++) {
            records.add(new Contracted_Charge_Serial__c(
                Base_State__c           = 'Active',
                Operational_Substate__c = 'None',
                SKU__c                  = 'BULK-SKU-' + i
            ));
        }
        insert records;
        return [SELECT Id, Base_State__c, Operational_Substate__c
                FROM Contracted_Charge_Serial__c
                WHERE SKU__c LIKE 'BULK-SKU-%'
                ORDER BY Name ASC
                LIMIT :count];
    }

    // ── Test 1: 200 valid transitions in one transaction ─────────────────────

    @IsTest
    static void test_Bulk200ValidTransitions() {
        List<Contracted_Charge_Serial__c> ccsList = createActiveCCSRecords(TOTAL);

        // Mix of event types all valid for Active/None
        String[] validEventTypes = new String[]{
            'ORDER_CANCEL_NO_REMOVAL',
            'ORDER_SWAP',
            'ORDER_RELO',
            'ORDER_REPO',
            'ORDER_BUYOUT',
            'ORDER_TRANSFER_OWNERSHIP',
            'ORDER_PRICE_UPLIFT',
            'ORDER_RATE_CHANGE',
            'IP_DETAILS_CHANGED'
        };

        List<GTSE_EventDTO> events = new List<GTSE_EventDTO>();
        for (Integer i = 0; i < TOTAL; i++) {
            String eventType = validEventTypes[Math.mod(i, validEventTypes.size())];
            events.add(new GTSE_EventDTO(
                ccsList[i].Id,
                'Ordering',
                eventType,
                new Map<String, Object>{ 'effectiveDate' => '2026-06-01', 'newRate' => 100.00 }
            ));
        }

        Test.startTest();
        List<GTSE_Engine.ResultDTO> results = GTSE_Engine.processEvents(events);
        Test.stopTest();

        System.assertEquals(TOTAL, results.size(), 'Expected result for each event');

        Integer successCount = 0;
        for (GTSE_Engine.ResultDTO r : results) {
            if (r.success) successCount++;
        }
        System.assertEquals(TOTAL, successCount, 'All 200 transitions should succeed');

        // Spot-check audit logs
        List<State_Transition_Log__c> logs = [
            SELECT Id FROM State_Transition_Log__c
            WHERE CCS__c IN :new Map<Id, Contracted_Charge_Serial__c>(ccsList).keySet()
        ];
        System.assertEquals(TOTAL, logs.size(), 'Expected 200 audit log records');
    }

    // ── Test 2: 150 valid + 50 invalid mixed batch ────────────────────────────

    @IsTest
    static void test_Bulk150Valid50Invalid() {
        List<Contracted_Charge_Serial__c> ccsList = createActiveCCSRecords(TOTAL);

        List<GTSE_EventDTO> events = new List<GTSE_EventDTO>();

        // First 150 — valid (ORDER_CANCEL_NO_REMOVAL on Active/None → Terminated/None)
        for (Integer i = 0; i < VALID_COUNT; i++) {
            events.add(new GTSE_EventDTO(
                ccsList[i].Id, 'Ordering', 'ORDER_CANCEL_NO_REMOVAL',
                new Map<String, Object>()
            ));
        }

        // Last 50 — invalid (PROV_REMOVAL_COMPLETED on Active/None — no matching rule)
        for (Integer i = VALID_COUNT; i < TOTAL; i++) {
            events.add(new GTSE_EventDTO(
                ccsList[i].Id, 'Provisioning', 'PROV_REMOVAL_COMPLETED',
                new Map<String, Object>()
            ));
        }

        Test.startTest();
        List<GTSE_Engine.ResultDTO> results = GTSE_Engine.processEvents(events);
        Test.stopTest();

        System.assertEquals(TOTAL, results.size());

        Integer successCount = 0;
        Integer failCount    = 0;
        for (GTSE_Engine.ResultDTO r : results) {
            if (r.success) {
                successCount++;
                System.assertEquals('Terminated / None', r.newState,
                    'Valid transitions should end in Terminated/None');
            } else {
                failCount++;
            }
        }
        System.assertEquals(VALID_COUNT,   successCount, 'Expected 150 successes');
        System.assertEquals(INVALID_COUNT, failCount,    'Expected 50 failures');

        // Invalid records should have CR records
        Set<Id> invalidCCSIds = new Set<Id>();
        for (Integer i = VALID_COUNT; i < TOTAL; i++) {
            invalidCCSIds.add(ccsList[i].Id);
        }
        List<Conflict_Resolution__c> crs = [
            SELECT Id FROM Conflict_Resolution__c
            WHERE CCS__c IN :invalidCCSIds
              AND Conflict_Type__c = 'Invalid_Transition'
        ];
        System.assertEquals(INVALID_COUNT, crs.size(),
            'Expected 50 Invalid_Transition conflict records');

        // Valid records should be in Terminated/None; invalid should still be Active/None
        List<Contracted_Charge_Serial__c> afterCCS = [
            SELECT Id, Base_State__c, Operational_Substate__c
            FROM Contracted_Charge_Serial__c
            WHERE Id IN :new Map<Id, Contracted_Charge_Serial__c>(ccsList).keySet()
        ];
        for (Contracted_Charge_Serial__c c : afterCCS) {
            Boolean wasValid = !invalidCCSIds.contains(c.Id);
            if (wasValid) {
                System.assertEquals('Terminated', c.Base_State__c,
                    'Valid CCS should be Terminated');
            } else {
                System.assertEquals('Active', c.Base_State__c,
                    'Invalid CCS should remain Active');
            }
        }
    }

    // ── Test 3: Governor limit smoke test (SOQL / DML / CPU) ─────────────────

    @IsTest
    static void test_Bulk200_GovernorLimits() {
        List<Contracted_Charge_Serial__c> ccsList = createActiveCCSRecords(TOTAL);

        List<GTSE_EventDTO> events = new List<GTSE_EventDTO>();
        for (Integer i = 0; i < TOTAL; i++) {
            events.add(new GTSE_EventDTO(
                ccsList[i].Id, 'Ordering', 'ORDER_BUYOUT', new Map<String, Object>()
            ));
        }

        Test.startTest();
        List<GTSE_Engine.ResultDTO> results = GTSE_Engine.processEvents(events);
        Test.stopTest();

        // If we got here without a LimitException the test passes
        Integer soqlUsed = Limits.getQueries();
        Integer dmlUsed  = Limits.getDmlStatements();
        System.assert(soqlUsed  <= Limits.getLimitQueries(),       'SOQL limit breached');
        System.assert(dmlUsed   <= Limits.getLimitDmlStatements(), 'DML limit breached');

        for (GTSE_Engine.ResultDTO r : results) {
            System.assert(r.success, 'All bulk buyout transitions should succeed: ' + r.errorMessage);
        }
    }
}
