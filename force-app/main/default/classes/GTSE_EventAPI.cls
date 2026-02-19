/**
 * GTSE_EventAPI
 * REST endpoint for the Ground Truth State Engine.
 *
 * Single event:
 *   POST /services/apexrest/gtse/event
 *   Body: { "ccsId":"...", "eventSource":"...", "eventType":"...", "payload":{} }
 *   Response: { "success":true, "newState":"Active / None", "actions":["..."], "conflictId":"..." }
 *
 * Bulk events:
 *   POST /services/apexrest/gtse/event
 *   Body: { "events": [{...}, {...}] }
 *   Response: { "results": [ {success,newState,actions,conflictId,errorMessage}, ... ] }
 */
@RestResource(urlMapping='/gtse/event')
global with sharing class GTSE_EventAPI {

    @HttpPost
    global static void handlePost() {
        RestRequest  req  = RestContext.request;
        RestResponse resp = RestContext.response;
        resp.addHeader('Content-Type', 'application/json');

        try {
            String body = req.requestBody.toString();
            Map<String, Object> raw = (Map<String, Object>) JSON.deserializeUntyped(body);

            if (raw.containsKey('events')) {
                // ── Bulk mode ─────────────────────────────────────────────
                List<GTSE_EventDTO> events = GTSE_EventDTO.listFromJSON(body);
                List<GTSE_Engine.ResultDTO> results = GTSE_Engine.processEvents(events);

                List<Map<String, Object>> resultList = new List<Map<String, Object>>();
                for (GTSE_Engine.ResultDTO r : results) {
                    resultList.add(resultToMap(r));
                }
                resp.statusCode = 200;
                resp.responseBody = Blob.valueOf(JSON.serialize(
                    new Map<String, Object>{ 'results' => resultList }
                ));

            } else {
                // ── Single-event mode ──────────────────────────────────────
                GTSE_EventDTO event = GTSE_EventDTO.fromJSON(body);
                GTSE_Engine.ResultDTO result = GTSE_Engine.processEvent(event);

                resp.statusCode = result.success ? 200 : 422;
                resp.responseBody = Blob.valueOf(JSON.serialize(resultToMap(result)));
            }

        } catch (Exception e) {
            resp.statusCode = 500;
            resp.responseBody = Blob.valueOf(JSON.serialize(new Map<String, Object>{
                'success'      => false,
                'errorMessage' => e.getMessage(),
                'stackTrace'   => e.getStackTraceString()
            }));
        }
    }

    private static Map<String, Object> resultToMap(GTSE_Engine.ResultDTO r) {
        return new Map<String, Object>{
            'success'      => r.success,
            'ccsId'        => r.ccsId,
            'newState'     => r.newState,
            'actions'      => r.actions,
            'conflictId'   => r.conflictId,
            'errorMessage' => r.errorMessage
        };
    }
}
