/**
 * GTSE_EventAPI_LWC
 * Apex controller methods callable from the gtseTestHarness LWC.
 */
public with sharing class GTSE_EventAPI_LWC {

    @AuraEnabled
    public static Map<String, Object> fireEvent(
        String ccsId,
        String eventSource,
        String eventType,
        String payloadJson
    ) {
        Map<String, Object> payloadMap = new Map<String, Object>();
        if (String.isNotBlank(payloadJson)) {
            payloadMap = (Map<String, Object>) JSON.deserializeUntyped(payloadJson);
        }

        GTSE_EventDTO dto = new GTSE_EventDTO(ccsId, eventSource, eventType, payloadMap);
        GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(dto);

        return new Map<String, Object>{
            'success'      => result.success,
            'newState'     => result.newState,
            'actions'      => result.actions,
            'conflictId'   => result.conflictId,
            'errorMessage' => result.errorMessage
        };
    }

    @AuraEnabled(cacheable=false)
    public static Map<String, Object> getCCSRecord(String ccsId) {
        Contracted_Charge_Serial__c ccs = [
            SELECT Id, Name, Composite_State__c, Last_Transition_Event__c, Is_Conflicted__c
            FROM Contracted_Charge_Serial__c
            WHERE Id = :ccsId
            LIMIT 1
        ];
        return new Map<String, Object>{
            'Id'                       => ccs.Id,
            'Name'                     => ccs.Name,
            'Composite_State__c'       => ccs.Composite_State__c,
            'Last_Transition_Event__c' => ccs.Last_Transition_Event__c,
            'Is_Conflicted__c'         => ccs.Is_Conflicted__c
        };
    }

    @AuraEnabled(cacheable=false)
    public static List<State_Transition_Log__c> getTransitionLogs(String ccsId) {
        return [
            SELECT Event_Type__c, From_Base_State__c, From_Operational_Substate__c,
                   To_Base_State__c, To_Operational_Substate__c, Action_Taken__c,
                   Was_Conflict_Raised__c, Transitioned_At__c, Transitioned_By__c
            FROM State_Transition_Log__c
            WHERE CCS__c = :ccsId
            ORDER BY Transitioned_At__c DESC
            LIMIT 10
        ];
    }

    @AuraEnabled(cacheable=false)
    public static List<Conflict_Resolution__c> getOpenConflicts(String ccsId) {
        return [
            SELECT Conflict_Type__c, Priority__c, Status__c, Description__c, Detected_At__c
            FROM Conflict_Resolution__c
            WHERE CCS__c = :ccsId
              AND Status__c = 'Open'
            ORDER BY Detected_At__c DESC
            LIMIT 20
        ];
    }
}
