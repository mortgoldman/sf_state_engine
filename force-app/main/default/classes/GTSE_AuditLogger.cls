/**
 * GTSE_AuditLogger
 * Writes immutable State_Transition_Log__c records after every processEvent call.
 * Supports bulk insert via the bulkLog() method.
 */
public with sharing class GTSE_AuditLogger {

    public class LogEntry {
        public String  ccsId;
        public String  fromBase;
        public String  fromSub;
        public String  toBase;
        public String  toSub;
        public String  eventSource;
        public String  eventType;
        public String  payloadJson;
        public String  actionTaken;
        public Boolean wasConflictRaised;
    }

    /**
     * Single-record convenience wrapper.
     */
    public static void log(LogEntry entry) {
        bulkLog(new List<LogEntry>{ entry });
    }

    /**
     * Bulk insert — all logs for one transaction written together to minimise DML.
     */
    public static void bulkLog(List<LogEntry> entries) {
        List<State_Transition_Log__c> records = new List<State_Transition_Log__c>();
        String runningUser = UserInfo.getName();
        DateTime now = DateTime.now();

        for (LogEntry e : entries) {
            State_Transition_Log__c rec = new State_Transition_Log__c(
                CCS__c                        = e.ccsId,
                From_Base_State__c            = e.fromBase,
                From_Operational_Substate__c  = e.fromSub,
                To_Base_State__c              = e.toBase,
                To_Operational_Substate__c    = e.toSub,
                Event_Source__c               = e.eventSource,
                Event_Type__c                 = e.eventType,
                Event_Payload__c              = e.payloadJson,
                Action_Taken__c               = e.actionTaken,
                Was_Conflict_Raised__c        = e.wasConflictRaised,
                Transitioned_At__c            = now,
                Transitioned_By__c            = runningUser
            );
            records.add(rec);
        }

        if (!records.isEmpty()) {
            insert records;
        }
    }
}
