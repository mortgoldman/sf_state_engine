/**
 * GTSE_Engine
 * Main orchestrator. Coordinates validation, state application, audit logging,
 * action dispatch, and conflict management for each CCS event.
 *
 * Supports both single-record and bulk (up to 200) entry points.
 */
public with sharing class GTSE_Engine {

    // ── Result DTO returned to callers ────────────────────────────────────────

    public class ResultDTO {
        public Boolean success      { get; set; }
        public String  ccsId        { get; set; }
        public String  newState     { get; set; }   // composite "Base / Sub"
        public List<String> actions { get; set; }
        public String  conflictId   { get; set; }
        public String  errorMessage { get; set; }

        public ResultDTO() {
            this.actions = new List<String>();
        }
    }

    // ── Single-record entry point ─────────────────────────────────────────────

    public static ResultDTO processEvent(GTSE_EventDTO event) {
        List<ResultDTO> results = processEvents(new List<GTSE_EventDTO>{ event });
        return results[0];
    }

    // ── Bulk entry point ──────────────────────────────────────────────────────

    public static List<ResultDTO> processEvents(List<GTSE_EventDTO> events) {
        List<ResultDTO> results = new List<ResultDTO>();

        // 1. Collect unique CCS IDs and query with FOR UPDATE (row-level lock)
        Set<String> ccsIds = new Set<String>();
        for (GTSE_EventDTO e : events) {
            if (String.isNotBlank(e.ccsId)) {
                ccsIds.add(e.ccsId);
            }
        }

        Map<Id, Contracted_Charge_Serial__c> ccsMap = new Map<Id, Contracted_Charge_Serial__c>(
            [SELECT Id, Name, Base_State__c, Operational_Substate__c, Is_Conflicted__c,
                    Last_Transition_Event__c,
                    Transition_Count__c, Conflict_Count__c, Last_Conflict_At__c,
                    Install_Date__c, Cancel_Date__c, Provisioning_Status__c, Last_Prov_Update__c,
                    Account__c, Monthly_Rate__c, Contract_Start__c, Contract_End__c,
                    Serial_Number__c, Contracted_SKU__c, Actual_SKU__c,
                    Installed_Product__c, Contracted_Site__c, Actual_Site__c
             FROM Contracted_Charge_Serial__c
             WHERE Id IN :ccsIds
             FOR UPDATE]
        );

        // 2. Per-event processing
        List<Contracted_Charge_Serial__c>  ccsToUpdate  = new List<Contracted_Charge_Serial__c>();
        List<GTSE_AuditLogger.LogEntry>    logEntries   = new List<GTSE_AuditLogger.LogEntry>();
        List<GTSE_ConflictManager.ConflictEntry> conflictEntries = new List<GTSE_ConflictManager.ConflictEntry>();

        for (GTSE_EventDTO event : events) {
            ResultDTO result = new ResultDTO();
            result.ccsId = event.ccsId;

            Contracted_Charge_Serial__c ccs = ccsMap.get(event.ccsId);
            if (ccs == null) {
                result.success      = false;
                result.errorMessage = 'CCS record not found: ' + event.ccsId;
                results.add(result);
                continue;
            }

            String fromBase = ccs.Base_State__c;
            String fromSub  = ccs.Operational_Substate__c;

            // 3. Validate
            GTSE_TransitionValidator.ValidationResult vr =
                GTSE_TransitionValidator.validate(ccs, event);

            GTSE_AuditLogger.LogEntry logEntry = new GTSE_AuditLogger.LogEntry();
            logEntry.ccsId       = ccs.Id;
            logEntry.fromBase    = fromBase;
            logEntry.fromSub     = fromSub;
            logEntry.eventSource = event.eventSource;
            logEntry.eventType   = event.eventType;
            logEntry.payloadJson = JSON.serialize(event.payload);

            if (!vr.isValid) {
                // Invalid transition — raise conflict, log, return failure
                result.success      = false;
                result.errorMessage = vr.failureReason;
                result.newState     = fromBase + ' / ' + fromSub;

                GTSE_ConflictManager.ConflictEntry ce = new GTSE_ConflictManager.ConflictEntry();
                ce.ccsId        = ccs.Id;
                ce.conflictType = 'Invalid_Transition';
                ce.description  = vr.failureReason;
                conflictEntries.add(ce);

                logEntry.toBase              = fromBase;
                logEntry.toSub               = fromSub;
                logEntry.actionTaken         = 'INVALID - ' + vr.failureReason;
                logEntry.wasConflictRaised   = true;
                logEntries.add(logEntry);

                results.add(result);
                continue;
            }

            GTSE_Transition__mdt rule = vr.rule;

            // 4. Determine target state (wildcard = preserve current)
            String toBase = (rule.To_Base_State__c == '*') ? fromBase : rule.To_Base_State__c;
            String toSub  = (rule.To_Operational_Substate__c == '*') ? fromSub : rule.To_Operational_Substate__c;

            // 5. Apply state change and lifecycle fields to CCS
            ccs.Base_State__c              = toBase;
            ccs.Operational_Substate__c    = toSub;
            ccs.Last_Transition_Event__c   = event.eventType;
            ccs.Transition_Count__c        = (ccs.Transition_Count__c == null ? 0 : ccs.Transition_Count__c) + 1;

            // Stamp install date the first time the record reaches an Active state
            if (toBase == 'Active' && ccs.Install_Date__c == null) {
                ccs.Install_Date__c = Date.today();
            }
            // Stamp cancel date the first time the record reaches Terminated
            if (toBase == 'Terminated' && ccs.Cancel_Date__c == null) {
                ccs.Cancel_Date__c = Date.today();
            }
            // Provisioning status mirrors the operational substate
            if (toSub != 'None' && toSub != null) {
                ccs.Provisioning_Status__c = 'Pending';
            } else if (event.eventSource == 'Provisioning' && toSub == 'None') {
                ccs.Provisioning_Status__c = 'Provisioned';
            } else if (toBase == 'Terminated') {
                ccs.Provisioning_Status__c = 'Decommissioned';
            }
            if (event.eventSource == 'Provisioning') {
                ccs.Last_Prov_Update__c = DateTime.now();
            }
            ccsToUpdate.add(ccs);

            // 6. Build action list for response
            List<String> actionsTaken = new List<String>();
            if (String.isNotBlank(rule.Billing_Action__c))      actionsTaken.add(rule.Billing_Action__c);
            if (String.isNotBlank(rule.Provisioning_Action__c)) actionsTaken.add(rule.Provisioning_Action__c);

            // 7. Queue Platform Events / schedule changes
            GTSE_ActionDispatcher.DispatchContext ctx = new GTSE_ActionDispatcher.DispatchContext();
            ctx.rule              = rule;
            ctx.ccs               = ccs;
            ctx.event             = event;
            ctx.resolvedEventType = vr.remappedEventType;
            GTSE_ActionDispatcher.dispatch(ctx);

            // 8. Queue conflict record if rule requires it
            Boolean conflictRaised = false;
            if (rule.Raise_Conflict__c) {
                GTSE_ConflictManager.ConflictEntry ce = new GTSE_ConflictManager.ConflictEntry();
                ce.ccsId        = ccs.Id;
                ce.conflictType = 'Cancelled_WO_Conflict';
                ce.description  = 'Transition rule flagged conflict: ' + rule.DeveloperName +
                                  ' | Event: ' + event.eventType;
                conflictEntries.add(ce);
                conflictRaised  = true;
                ccs.Is_Conflicted__c    = true;
                ccs.Conflict_Count__c   = (ccs.Conflict_Count__c == null ? 0 : ccs.Conflict_Count__c) + 1;
                ccs.Last_Conflict_At__c = DateTime.now();
            }

            // 9. Build log entry
            logEntry.toBase            = toBase;
            logEntry.toSub             = toSub;
            logEntry.actionTaken       = String.join(actionsTaken, ', ');
            logEntry.wasConflictRaised = conflictRaised;
            logEntries.add(logEntry);

            result.success  = true;
            result.newState = toBase + ' / ' + toSub;
            result.actions  = actionsTaken;
            results.add(result);
        }

        // 10. Bulk DML — CCS updates
        if (!ccsToUpdate.isEmpty()) {
            update ccsToUpdate;
        }

        // 11. Audit logs
        if (!logEntries.isEmpty()) {
            GTSE_AuditLogger.bulkLog(logEntries);
        }

        // 12. Conflicts
        if (!conflictEntries.isEmpty()) {
            List<Id> conflictIds = GTSE_ConflictManager.bulkRaiseConflicts(conflictEntries);
            // Associate conflict IDs back to results that triggered them
            Integer conflictIdx = 0;
            for (ResultDTO r : results) {
                if (!r.success || (r.actions != null && r.actions.isEmpty() && r.conflictId == null)) {
                    // match by order — conflicts were appended in the same loop order
                }
            }
            // Simpler: find results that have wasConflictRaised and no conflictId yet
            Integer cidx = 0;
            for (ResultDTO r : results) {
                if (cidx >= conflictIds.size()) break;
                if (!r.success) {
                    r.conflictId = conflictIds[cidx++];
                }
            }
            for (ResultDTO r : results) {
                if (cidx >= conflictIds.size()) break;
                if (r.success && String.isBlank(r.conflictId)) {
                    // rule-raised conflict on a successful transition
                    // check if we have any remaining conflict IDs
                    // (these come from Raise_Conflict__c rules on valid transitions)
                    r.conflictId = conflictIds[cidx++];
                }
            }
        }

        // 13. Flush Platform Events
        GTSE_ActionDispatcher.flush();

        return results;
    }
}
