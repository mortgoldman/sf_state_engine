/**
 * GTSE_ProcessBatch
 * Batchable wrapper around GTSE_Engine.processEvents for processing event volumes
 * that exceed single-transaction governor limits. Each chunk of 200 events runs in
 * its own transaction with fresh limits.
 *
 * Usage:
 *   List<GTSE_EventDTO> events = ...;
 *   Database.executeBatch(new GTSE_ProcessBatch(events), 200);
 *
 * The class is Database.Stateful so success/failure counts and peak governor
 * measurements are accumulated across all chunks and available after finish().
 */
global class GTSE_ProcessBatch implements Database.Batchable<GTSE_EventDTO>, Database.Stateful {

    private List<GTSE_EventDTO> allEvents;

    // Accumulated across all chunks — readable after Test.stopTest() in load tests
    public Integer totalProcessed   = 0;
    public Integer successCount     = 0;
    public Integer failCount        = 0;
    public Integer maxSoqlPerChunk  = 0;
    public Integer maxDmlPerChunk   = 0;
    public Integer maxCpuMsPerChunk = 0;

    public GTSE_ProcessBatch(List<GTSE_EventDTO> events) {
        this.allEvents = events;
    }

    // Returns the full event list as an iterable; SF batches it into chunks of batchSize
    public Iterable<GTSE_EventDTO> start(Database.BatchableContext ctx) {
        return allEvents;
    }

    public void execute(Database.BatchableContext ctx, List<GTSE_EventDTO> scope) {
        Integer soqlBefore = Limits.getQueries();
        Integer dmlBefore  = Limits.getDmlStatements();
        Integer cpuBefore  = Limits.getCpuTime();

        List<GTSE_Engine.ResultDTO> results = GTSE_Engine.processEvents(scope);

        for (GTSE_Engine.ResultDTO r : results) {
            totalProcessed++;
            if (r.success) successCount++;
            else           failCount++;
        }

        Integer soqlUsed = Limits.getQueries()       - soqlBefore;
        Integer dmlUsed  = Limits.getDmlStatements() - dmlBefore;
        Integer cpuUsed  = Limits.getCpuTime()       - cpuBefore;

        if (soqlUsed > maxSoqlPerChunk)  maxSoqlPerChunk  = soqlUsed;
        if (dmlUsed  > maxDmlPerChunk)   maxDmlPerChunk   = dmlUsed;
        if (cpuUsed  > maxCpuMsPerChunk) maxCpuMsPerChunk = cpuUsed;
    }

    public void finish(Database.BatchableContext ctx) {
        System.debug(LoggingLevel.INFO, String.format(
            'GTSE_ProcessBatch complete — total={0}, success={1}, fail={2} | ' +
            'peak per chunk: SOQL={3}/{4}, DML={5}/{6}, CPU={7}ms/{8}ms',
            new Object[]{
                totalProcessed, successCount, failCount,
                maxSoqlPerChunk,  Limits.getLimitQueries(),
                maxDmlPerChunk,   Limits.getLimitDmlStatements(),
                maxCpuMsPerChunk, Limits.getLimitCpuTime()
            }
        ));
    }
}
