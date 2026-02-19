/**
 * GTSE_ActionDispatcher
 * Reads Billing_Action__c and Provisioning_Action__c from the matched MDT rule
 * and fires the appropriate Platform Events. Also inserts CCS_Schedule_Change__c
 * records for rate-change / price-uplift events.
 */
public with sharing class GTSE_ActionDispatcher {

    private static final Set<String> SCHEDULE_EVENTS = new Set<String>{
        'ORDER_RATE_CHANGE', 'ORDER_PRICE_UPLIFT', 'ORDER_TRANSFER_CONTRACT'
    };

    public class DispatchContext {
        public GTSE_Transition__mdt rule;
        public Contracted_Charge_Serial__c ccs;
        public GTSE_EventDTO event;
        public String resolvedEventType;  // after collapse remapping
    }

    // Accumulate events/records across bulk calls; caller flushes via flush()
    @TestVisible
    private static List<GTSE_Billing_Event__e>      pendingBillingEvents      = new List<GTSE_Billing_Event__e>();
    @TestVisible
    private static List<GTSE_Provisioning_Event__e> pendingProvisioningEvents = new List<GTSE_Provisioning_Event__e>();
    @TestVisible
    private static List<CCS_Schedule_Change__c>     pendingScheduleChanges    = new List<CCS_Schedule_Change__c>();

    public static void dispatch(DispatchContext ctx) {
        GTSE_Transition__mdt rule = ctx.rule;
        Contracted_Charge_Serial__c ccs = ctx.ccs;
        GTSE_EventDTO event = ctx.event;
        String payloadJson = JSON.serialize(event.payload);

        // Billing Platform Event
        if (String.isNotBlank(rule.Billing_Action__c)) {
            Date effectiveDate = getEffectiveDate(event);
            pendingBillingEvents.add(new GTSE_Billing_Event__e(
                CCS_Id__c       = ccs.Id,
                Action_Code__c  = rule.Billing_Action__c,
                Effective_Date__c = effectiveDate,
                Payload__c      = payloadJson
            ));
        }

        // Provisioning Platform Event
        if (String.isNotBlank(rule.Provisioning_Action__c)) {
            pendingProvisioningEvents.add(new GTSE_Provisioning_Event__e(
                CCS_Id__c         = ccs.Id,
                Action_Code__c    = rule.Provisioning_Action__c,
                Work_Order_Type__c= deriveWorkOrderType(ctx.resolvedEventType),
                Payload__c        = payloadJson
            ));
        }

        // Schedule Change record for rate/uplift events
        if (SCHEDULE_EVENTS.contains(ctx.resolvedEventType)) {
            String changeType = deriveScheduleChangeType(ctx.resolvedEventType);
            if (changeType != null) {
                pendingScheduleChanges.add(new CCS_Schedule_Change__c(
                    CCS__c              = ccs.Id,
                    Change_Type__c      = changeType,
                    Effective_Date__c   = getEffectiveDate(event),
                    New_Rate__c         = getNewRate(event),
                    Status__c           = 'Scheduled',
                    Source_Event_Type__c= ctx.resolvedEventType
                ));
            }
        }
    }

    /**
     * Flush all accumulated Platform Events and schedule-change records.
     * Call once per transaction after all dispatch() calls.
     */
    public static void flush() {
        if (!pendingBillingEvents.isEmpty()) {
            List<Database.SaveResult> br = EventBus.publish(pendingBillingEvents);
            pendingBillingEvents.clear();
        }
        if (!pendingProvisioningEvents.isEmpty()) {
            List<Database.SaveResult> pr = EventBus.publish(pendingProvisioningEvents);
            pendingProvisioningEvents.clear();
        }
        if (!pendingScheduleChanges.isEmpty()) {
            insert pendingScheduleChanges;
            pendingScheduleChanges.clear();
        }
    }

    // ── private helpers ──────────────────────────────────────────────────────

    private static Date getEffectiveDate(GTSE_EventDTO event) {
        Object raw = event.payload.get('effectiveDate');
        if (raw != null) {
            try { return Date.valueOf(String.valueOf(raw)); } catch (Exception e) {}
        }
        return Date.today();
    }

    private static Decimal getNewRate(GTSE_EventDTO event) {
        Object raw = event.payload.get('newRate');
        if (raw != null) {
            try { return Decimal.valueOf(String.valueOf(raw)); } catch (Exception e) {}
        }
        return null;
    }

    private static String deriveWorkOrderType(String eventType) {
        if (eventType == null) return null;
        Map<String, String> wot = new Map<String, String>{
            'ORDER_INSTALL_WITH_PROV' => 'Install',
            'ORDER_CANCEL_WITH_REMOVAL' => 'Removal',
            'ORDER_SWAP' => 'Swap',
            'ORDER_RELO' => 'Relocation',
            'ORDER_REPO' => 'Repossession',
            'PROV_SERVICE_SWAP' => 'Service_Swap',
            'PROV_IP_STATUS_CHANGE' => 'IP_Update'
        };
        return wot.get(eventType);
    }

    private static String deriveScheduleChangeType(String eventType) {
        if (eventType == 'ORDER_RATE_CHANGE')    return 'Rate_Change';
        if (eventType == 'ORDER_PRICE_UPLIFT')   return 'Price_Uplift';
        if (eventType == 'ORDER_TRANSFER_CONTRACT') return 'Ownership_Transfer';
        return null;
    }
}
