/**
 * GTSE_EventDTO
 * Inbound event payload wrapper. Holds all data for a single state-machine event.
 */
public with sharing class GTSE_EventDTO {

    public String ccsId        { get; set; }
    public String eventSource  { get; set; }   // Ordering | Provisioning | IP_Change
    public String eventType    { get; set; }   // from Event Catalog
    public Map<String, Object> payload { get; set; }

    public GTSE_EventDTO() {
        this.payload = new Map<String, Object>();
    }

    public GTSE_EventDTO(String ccsId, String eventSource, String eventType, Map<String, Object> payload) {
        this.ccsId       = ccsId;
        this.eventSource = eventSource;
        this.eventType   = eventType;
        this.payload     = payload != null ? payload : new Map<String, Object>();
    }

    /**
     * Deserialise a single-event JSON body into a GTSE_EventDTO.
     * Expected shape: { "ccsId":"...", "eventSource":"...", "eventType":"...", "payload":{} }
     */
    public static GTSE_EventDTO fromJSON(String jsonStr) {
        Map<String, Object> raw = (Map<String, Object>) JSON.deserializeUntyped(jsonStr);
        GTSE_EventDTO dto = new GTSE_EventDTO();
        dto.ccsId       = (String) raw.get('ccsId');
        dto.eventSource = (String) raw.get('eventSource');
        dto.eventType   = (String) raw.get('eventType');
        Object p = raw.get('payload');
        dto.payload = p instanceof Map<String, Object>
            ? (Map<String, Object>) p
            : new Map<String, Object>();
        return dto;
    }

    /**
     * Deserialise a bulk JSON body into a list of GTSE_EventDTO.
     * Expected shape: { "events": [ {...}, {...} ] }
     */
    public static List<GTSE_EventDTO> listFromJSON(String jsonStr) {
        Map<String, Object> raw = (Map<String, Object>) JSON.deserializeUntyped(jsonStr);
        List<Object> eventsRaw = (List<Object>) raw.get('events');
        List<GTSE_EventDTO> result = new List<GTSE_EventDTO>();
        for (Object o : eventsRaw) {
            Map<String, Object> m = (Map<String, Object>) o;
            GTSE_EventDTO dto = new GTSE_EventDTO();
            dto.ccsId       = (String) m.get('ccsId');
            dto.eventSource = (String) m.get('eventSource');
            dto.eventType   = (String) m.get('eventType');
            Object p = m.get('payload');
            dto.payload = p instanceof Map<String, Object>
                ? (Map<String, Object>) p
                : new Map<String, Object>();
            result.add(dto);
        }
        return result;
    }
}
