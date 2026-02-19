/**
 * GTSE_TransitionValidator
 * Looks up the GTSE_Transition__mdt table for a matching rule given the
 * current CCS state and the inbound event. Handles exact matches first,
 * then wildcard (*) matches. Also encapsulates the POC collapse-map logic.
 */
public with sharing class GTSE_TransitionValidator {

    // Collapse map: (fromBase|fromSub|incomingEventType) -> remappedEventType
    // For POC these rules are hardcoded; a full MDT-driven table is a future enhancement.
    @TestVisible
    private static final Map<String, String> COLLAPSE_MAP = new Map<String, String>{
        'Nascent|Pending_Install|ORDER_SWAP'  => 'ORDER_INSTALL_WITH_PROV',
        'Nascent|Pending_Install|ORDER_RELO'  => 'ORDER_INSTALL_WITH_PROV',
        'Nascent|Pending_Install|ORDER_REPO'  => 'ORDER_INSTALL_WITH_PROV'
    };

    public class ValidationResult {
        public Boolean isValid             { get; private set; }
        public GTSE_Transition__mdt rule   { get; private set; }
        public String  remappedEventType   { get; private set; }
        public String  failureReason       { get; private set; }

        public ValidationResult(GTSE_Transition__mdt rule, String remappedEventType) {
            this.isValid           = true;
            this.rule              = rule;
            this.remappedEventType = remappedEventType;
        }

        public ValidationResult(String failureReason) {
            this.isValid       = false;
            this.failureReason = failureReason;
        }
    }

    /**
     * Primary entry point. Returns a ValidationResult indicating whether the
     * event is a valid transition for the CCS's current state, and which MDT
     * rule matched.
     */
    public static ValidationResult validate(Contracted_Charge_Serial__c ccs, GTSE_EventDTO event) {
        String fromBase = ccs.Base_State__c;
        String fromSub  = ccs.Operational_Substate__c;
        String eventType = event.eventType;

        // 1. Apply collapse map
        String collapseKey = fromBase + '|' + fromSub + '|' + eventType;
        if (COLLAPSE_MAP.containsKey(collapseKey)) {
            eventType = COLLAPSE_MAP.get(collapseKey);
        }

        // 2. Load all enabled rules for this event type
        List<GTSE_Transition__mdt> candidates = [
            SELECT Id, DeveloperName, Label,
                   From_Base_State__c, From_Operational_Substate__c,
                   Event_Source__c, Event_Type__c,
                   To_Base_State__c, To_Operational_Substate__c,
                   Billing_Action__c, Provisioning_Action__c,
                   Raise_Conflict__c, Is_Valid__c
            FROM GTSE_Transition__mdt
            WHERE Event_Type__c = :eventType
              AND Is_Valid__c = true
        ];

        if (candidates.isEmpty()) {
            return new ValidationResult('No transition rules found for event type: ' + eventType);
        }

        // 3. Prefer exact match; fall back to wildcard
        GTSE_Transition__mdt exactMatch    = null;
        GTSE_Transition__mdt wildcardMatch = null;

        for (GTSE_Transition__mdt rule : candidates) {
            Boolean baseMatches = (rule.From_Base_State__c == '*' || rule.From_Base_State__c == fromBase);
            Boolean subMatches  = (rule.From_Operational_Substate__c == '*' || rule.From_Operational_Substate__c == fromSub);

            if (!baseMatches || !subMatches) {
                continue;
            }

            if (rule.From_Base_State__c != '*' && rule.From_Operational_Substate__c != '*') {
                exactMatch = rule;
                break;
            } else {
                wildcardMatch = rule;
            }
        }

        GTSE_Transition__mdt matched = exactMatch != null ? exactMatch : wildcardMatch;

        if (matched == null) {
            return new ValidationResult(
                'Invalid transition: no rule matches state [' + fromBase + ' / ' + fromSub +
                '] for event [' + eventType + ']'
            );
        }

        return new ValidationResult(matched, eventType);
    }
}
