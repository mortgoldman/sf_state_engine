/**
 * GTSE_ConflictManager
 * Creates Conflict_Resolution__c records and flags the CCS when the engine
 * detects an inconsistency or an invalid transition.
 */
public with sharing class GTSE_ConflictManager {

    private static final Map<String, String> PRIORITY_MAP = new Map<String, String>{
        'Link_Break'           => 'High',
        'Invalid_Transition'   => 'High',
        'Cancelled_WO_Conflict'=> 'Medium',
        'Detail_Mismatch'      => 'Medium'
    };

    public class ConflictEntry {
        public String ccsId;
        public String conflictType;   // Link_Break | Detail_Mismatch | Cancelled_WO_Conflict | Invalid_Transition
        public String description;
    }

    /**
     * Single-record convenience wrapper. Returns the Id of the new CR.
     */
    public static Id raiseConflict(String ccsId, String conflictType, String description) {
        List<ConflictEntry> entries = new List<ConflictEntry>{
            new ConflictEntry()
        };
        entries[0].ccsId        = ccsId;
        entries[0].conflictType = conflictType;
        entries[0].description  = description;

        List<Id> ids = bulkRaiseConflicts(entries);
        return ids.isEmpty() ? null : ids[0];
    }

    /**
     * Bulk insert conflict records and flag each referenced CCS.
     */
    public static List<Id> bulkRaiseConflicts(List<ConflictEntry> entries) {
        List<Conflict_Resolution__c> crList = new List<Conflict_Resolution__c>();
        Set<String> ccsIds = new Set<String>();
        DateTime now = DateTime.now();

        for (ConflictEntry e : entries) {
            String priority = PRIORITY_MAP.containsKey(e.conflictType)
                ? PRIORITY_MAP.get(e.conflictType)
                : 'Low';

            crList.add(new Conflict_Resolution__c(
                CCS__c          = e.ccsId,
                Conflict_Type__c= e.conflictType,
                Description__c  = e.description,
                Status__c       = 'Open',
                Priority__c     = priority,
                Detected_At__c  = now
            ));
            if (String.isNotBlank(e.ccsId)) {
                ccsIds.add(e.ccsId);
            }
        }

        if (!crList.isEmpty()) {
            insert crList;
        }

        // Flag all affected CCS records
        if (!ccsIds.isEmpty()) {
            List<Contracted_Charge_Serial__c> toUpdate = new List<Contracted_Charge_Serial__c>();
            for (String id : ccsIds) {
                toUpdate.add(new Contracted_Charge_Serial__c(
                    Id              = id,
                    Is_Conflicted__c= true
                ));
            }
            update toUpdate;
        }

        List<Id> resultIds = new List<Id>();
        for (Conflict_Resolution__c cr : crList) {
            resultIds.add(cr.Id);
        }
        return resultIds;
    }
}
