/**
 * GTSE_Engine_Test
 * Unit tests — one test method per state transition row.
 * Uses @TestSetup to create baseline CCS records for each starting state.
 * Records are identified by Serial_Number__c (8-char field, e.g. 'SN-00001').
 */
@IsTest
private class GTSE_Engine_Test {

    // ── Shared test data ──────────────────────────────────────────────────────

    @TestSetup
    static void makeData() {
        List<Contracted_Charge_Serial__c> records = new List<Contracted_Charge_Serial__c>{
            new Contracted_Charge_Serial__c(Base_State__c='Nascent',    Operational_Substate__c='None',            Serial_Number__c='SN-00001'),
            new Contracted_Charge_Serial__c(Base_State__c='Active',     Operational_Substate__c='None',            Serial_Number__c='SN-00002'),
            new Contracted_Charge_Serial__c(Base_State__c='Terminated', Operational_Substate__c='Pending_Removal', Serial_Number__c='SN-00003'),
            new Contracted_Charge_Serial__c(Base_State__c='Active',     Operational_Substate__c='Pending_Swap',    Serial_Number__c='SN-00004'),
            new Contracted_Charge_Serial__c(Base_State__c='Active',     Operational_Substate__c='Pending_Relo',    Serial_Number__c='SN-00005'),
            new Contracted_Charge_Serial__c(Base_State__c='Active',     Operational_Substate__c='Pending_Repo',    Serial_Number__c='SN-00006')
        };
        insert records;
    }

    // ── Helpers ───────────────────────────────────────────────────────────────

    private static Contracted_Charge_Serial__c getCCS(String serialNum) {
        return [SELECT Id, Base_State__c, Operational_Substate__c, Is_Conflicted__c,
                       Last_Transition_Event__c
                FROM Contracted_Charge_Serial__c WHERE Serial_Number__c = :serialNum LIMIT 1];
    }

    private static GTSE_EventDTO makeEvent(String ccsId, String source, String eventType) {
        return new GTSE_EventDTO(ccsId, source, eventType, new Map<String, Object>());
    }

    private static void assertState(String serialNum, String expectedBase, String expectedSub) {
        Contracted_Charge_Serial__c ccs = getCCS(serialNum);
        System.assertEquals(expectedBase, ccs.Base_State__c,
            serialNum + ' base state mismatch');
        System.assertEquals(expectedSub, ccs.Operational_Substate__c,
            serialNum + ' substate mismatch');
    }

    private static void assertLogExists(String ccsId, String eventType) {
        List<State_Transition_Log__c> logs = [
            SELECT Id FROM State_Transition_Log__c
            WHERE CCS__c = :ccsId AND Event_Type__c = :eventType
            LIMIT 1
        ];
        System.assertNotEquals(0, logs.size(),
            'Expected audit log for eventType=' + eventType);
    }

    // ── Transition 1: Nascent/None + ORDER_INSTALL_WITH_PROV ─────────────────

    @IsTest
    static void test_Nascent_None_OrderInstallWithProv() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00001');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Ordering', 'ORDER_INSTALL_WITH_PROV')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00001', 'Nascent', 'Pending_Install');
        assertLogExists(ccs.Id, 'ORDER_INSTALL_WITH_PROV');
        System.assert(result.actions.contains('CREATE_INSTALL_WO'), 'Expected prov action');
    }

    // ── Transition 2: Nascent/None + ORDER_INSTALL_NO_PROV ───────────────────

    @IsTest
    static void test_Nascent_None_OrderInstallNoProv() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00001');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Ordering', 'ORDER_INSTALL_NO_PROV')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00001', 'Active', 'None');
        System.assert(result.actions.contains('DELIVER_NEW_CHARGES'), 'Expected billing action');
    }

    // ── Transition 3: Active/None + ORDER_CANCEL_WITH_REMOVAL ────────────────

    @IsTest
    static void test_Active_None_OrderCancelWithRemoval() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Ordering', 'ORDER_CANCEL_WITH_REMOVAL')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Terminated', 'Pending_Removal');
        System.assert(result.actions.contains('REMOVE_PRODUCT'), 'Expected billing action');
        System.assert(result.actions.contains('CREATE_REMOVAL_WO'), 'Expected prov action');
    }

    // ── Transition 4: Active/None + ORDER_CANCEL_NO_REMOVAL ──────────────────

    @IsTest
    static void test_Active_None_OrderCancelNoRemoval() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Ordering', 'ORDER_CANCEL_NO_REMOVAL')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Terminated', 'None');
    }

    // ── Transition 5: Active/None + ORDER_SWAP ────────────────────────────────

    @IsTest
    static void test_Active_None_OrderSwap() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Ordering', 'ORDER_SWAP')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Active', 'Pending_Swap');
        System.assert(result.actions.contains('CREATE_SWAP_WO'), 'Expected prov action');
    }

    // ── Transition 6: Active/None + ORDER_RELO ────────────────────────────────

    @IsTest
    static void test_Active_None_OrderRelo() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Ordering', 'ORDER_RELO')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Active', 'Pending_Relo');
    }

    // ── Transition 7: Active/None + ORDER_REPO ────────────────────────────────

    @IsTest
    static void test_Active_None_OrderRepo() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Ordering', 'ORDER_REPO')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Active', 'Pending_Repo');
    }

    // ── Transition 8: Terminated/Pending_Removal + PROV_REMOVAL_COMPLETED ────

    @IsTest
    static void test_Terminated_PendingRemoval_ProvRemovalCompleted() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00003');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Provisioning', 'PROV_REMOVAL_COMPLETED')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00003', 'Terminated', 'None');
    }

    // ── Transition 9: Terminated/Pending_Removal + PROV_REMOVAL_CANCELLED (CR)

    @IsTest
    static void test_Terminated_PendingRemoval_ProvRemovalCancelled() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00003');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Provisioning', 'PROV_REMOVAL_CANCELLED')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00003', 'Terminated', 'Pending_Removal');
        List<Conflict_Resolution__c> crs = [
            SELECT Id FROM Conflict_Resolution__c WHERE CCS__c = :ccs.Id LIMIT 1
        ];
        System.assertNotEquals(0, crs.size(), 'Expected a Conflict_Resolution record');
    }

    // ── Transition 10: Active/Pending_Swap + PROV_SWAP_COMPLETED ─────────────

    @IsTest
    static void test_Active_PendingSwap_ProvSwapCompleted() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00004');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Provisioning', 'PROV_SWAP_COMPLETED')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00004', 'Active', 'None');
        System.assert(result.actions.contains('DELIVER_REVISED_CHARGES'), 'Expected billing action');
    }

    // ── Transition 11: Active/Pending_Swap + PROV_SWAP_CANCELLED ─────────────

    @IsTest
    static void test_Active_PendingSwap_ProvSwapCancelled() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00004');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Provisioning', 'PROV_SWAP_CANCELLED')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00004', 'Active', 'None');
    }

    // ── Transition 12: Active/Pending_Relo + PROV_RELO_COMPLETED ─────────────

    @IsTest
    static void test_Active_PendingRelo_ProvReloCompleted() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00005');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Provisioning', 'PROV_RELO_COMPLETED')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00005', 'Active', 'None');
        System.assert(result.actions.contains('DELIVER_REVISED_CHARGES'), 'Expected billing action');
    }

    // ── Transition 13: Active/Pending_Relo + PROV_RELO_CANCELLED ─────────────

    @IsTest
    static void test_Active_PendingRelo_ProvReloCancelled() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00005');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Provisioning', 'PROV_RELO_CANCELLED')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00005', 'Active', 'None');
    }

    // ── Transition 14: Active/Pending_Repo + PROV_REPO_COMPLETED ─────────────

    @IsTest
    static void test_Active_PendingRepo_ProvRepoCompleted() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00006');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Provisioning', 'PROV_REPO_COMPLETED')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00006', 'Terminated', 'None');
        System.assert(result.actions.contains('REMOVE_PRODUCT'), 'Expected billing action');
    }

    // ── Transition 15: Active/Pending_Repo + PROV_REPO_CANCELLED ─────────────

    @IsTest
    static void test_Active_PendingRepo_ProvRepoCancelled() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00006');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Provisioning', 'PROV_REPO_CANCELLED')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00006', 'Active', 'None');
    }

    // ── Transition 16: Active/None + ORDER_PRICE_UPLIFT ──────────────────────

    @IsTest
    static void test_Active_None_OrderPriceUplift() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        Map<String, Object> payload = new Map<String, Object>{
            'effectiveDate' => '2026-04-01',
            'newRate'       => 150.00
        };
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            new GTSE_EventDTO(ccs.Id, 'Ordering', 'ORDER_PRICE_UPLIFT', payload)
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Active', 'None');
        System.assert(result.actions.contains('SCHEDULE_RATE_CHANGE'), 'Expected billing action');
        List<CCS_Schedule_Change__c> sc = [
            SELECT Id, Change_Type__c FROM CCS_Schedule_Change__c WHERE CCS__c = :ccs.Id
        ];
        System.assertNotEquals(0, sc.size(), 'Expected schedule change record');
        System.assertEquals('Price_Uplift', sc[0].Change_Type__c);
    }

    // ── Transition 17: Active/None + ORDER_RATE_CHANGE ───────────────────────

    @IsTest
    static void test_Active_None_OrderRateChange() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            new GTSE_EventDTO(ccs.Id, 'Ordering', 'ORDER_RATE_CHANGE',
                new Map<String, Object>{ 'newRate' => 200.00 })
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Active', 'None');
    }

    // ── Transition 18: Wildcard + ORDER_TRANSFER_OWNERSHIP ───────────────────

    @IsTest
    static void test_Wildcard_OrderTransferOwnership() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Ordering', 'ORDER_TRANSFER_OWNERSHIP')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Active', 'None');
        System.assert(result.actions.contains('DELIVER_OWNERSHIP_TRANSFER'));
    }

    // ── Transition 19: Active/None + ORDER_BUYOUT ────────────────────────────

    @IsTest
    static void test_Active_None_OrderBuyout() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Ordering', 'ORDER_BUYOUT')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Active', 'None');
        System.assert(result.actions.contains('DELIVER_BUYOUT'));
    }

    // ── Transition 20: Wildcard + ORDER_TRANSFER_CONTRACT ────────────────────

    @IsTest
    static void test_Wildcard_OrderTransferContract() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Ordering', 'ORDER_TRANSFER_CONTRACT')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Active', 'None');
        System.assert(result.actions.contains('SCHEDULE_OWNERSHIP_TRANSFER'));
    }

    // ── Transition 21: Active/None + IP_DEACTIVATED (raises CR) ──────────────

    @IsTest
    static void test_Active_None_IPDeactivated() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'IP_Change', 'IP_DEACTIVATED')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Active', 'None');
        List<Conflict_Resolution__c> crs = [
            SELECT Id FROM Conflict_Resolution__c WHERE CCS__c = :ccs.Id
        ];
        System.assertNotEquals(0, crs.size(), 'Expected conflict resolution record');
    }

    // ── Transition 22: Active/None + IP_DETAILS_CHANGED ─────────────────────

    @IsTest
    static void test_Active_None_IPDetailsChanged() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'IP_Change', 'IP_DETAILS_CHANGED')
        );
        System.assert(result.success, result.errorMessage);
        assertState('SN-00002', 'Active', 'None');
    }

    // ── Invalid transition ────────────────────────────────────────────────────

    @IsTest
    static void test_InvalidTransition_RaisesConflict() {
        Contracted_Charge_Serial__c ccs = getCCS('SN-00002');
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent(ccs.Id, 'Provisioning', 'PROV_REMOVAL_COMPLETED')
        );
        System.assertEquals(false, result.success, 'Expected invalid transition');
        assertState('SN-00002', 'Active', 'None');
        List<Conflict_Resolution__c> crs = [
            SELECT Id, Conflict_Type__c FROM Conflict_Resolution__c WHERE CCS__c = :ccs.Id
        ];
        System.assertNotEquals(0, crs.size(), 'Expected conflict record');
        System.assertEquals('Invalid_Transition', crs[0].Conflict_Type__c);
    }

    // ── CCS not found ─────────────────────────────────────────────────────────

    @IsTest
    static void test_CCSNotFound() {
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(
            makeEvent('001000000000001AAA', 'Ordering', 'ORDER_INSTALL_NO_PROV')
        );
        System.assertEquals(false, result.success);
        System.assert(result.errorMessage.contains('not found'), result.errorMessage);
    }
}
