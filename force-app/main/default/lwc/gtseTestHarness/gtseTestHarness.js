import { LightningElement, track } from 'lwc';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import fireGTSEEvent    from '@salesforce/apex/GTSE_EventAPI_LWC.fireEvent';
import getCCSRecord     from '@salesforce/apex/GTSE_EventAPI_LWC.getCCSRecord';
import getTransitionLogs from '@salesforce/apex/GTSE_EventAPI_LWC.getTransitionLogs';
import getOpenConflicts  from '@salesforce/apex/GTSE_EventAPI_LWC.getOpenConflicts';

const ALL_EVENT_TYPES = [
    { value: 'ORDER_INSTALL_WITH_PROV',   label: 'ORDER_INSTALL_WITH_PROV',   source: 'Ordering' },
    { value: 'ORDER_INSTALL_NO_PROV',     label: 'ORDER_INSTALL_NO_PROV',     source: 'Ordering' },
    { value: 'ORDER_CANCEL_WITH_REMOVAL', label: 'ORDER_CANCEL_WITH_REMOVAL', source: 'Ordering' },
    { value: 'ORDER_CANCEL_NO_REMOVAL',   label: 'ORDER_CANCEL_NO_REMOVAL',   source: 'Ordering' },
    { value: 'ORDER_SWAP',                label: 'ORDER_SWAP',                source: 'Ordering' },
    { value: 'ORDER_RELO',                label: 'ORDER_RELO',                source: 'Ordering' },
    { value: 'ORDER_REPO',                label: 'ORDER_REPO',                source: 'Ordering' },
    { value: 'ORDER_PRICE_UPLIFT',        label: 'ORDER_PRICE_UPLIFT',        source: 'Ordering' },
    { value: 'ORDER_RATE_CHANGE',         label: 'ORDER_RATE_CHANGE',         source: 'Ordering' },
    { value: 'ORDER_TRANSFER_OWNERSHIP',  label: 'ORDER_TRANSFER_OWNERSHIP',  source: 'Ordering' },
    { value: 'ORDER_BUYOUT',              label: 'ORDER_BUYOUT',              source: 'Ordering' },
    { value: 'ORDER_TRANSFER_CONTRACT',   label: 'ORDER_TRANSFER_CONTRACT',   source: 'Ordering' },
    { value: 'PROV_REMOVAL_COMPLETED',    label: 'PROV_REMOVAL_COMPLETED',    source: 'Provisioning' },
    { value: 'PROV_REMOVAL_CANCELLED',    label: 'PROV_REMOVAL_CANCELLED',    source: 'Provisioning' },
    { value: 'PROV_SWAP_COMPLETED',       label: 'PROV_SWAP_COMPLETED',       source: 'Provisioning' },
    { value: 'PROV_SWAP_CANCELLED',       label: 'PROV_SWAP_CANCELLED',       source: 'Provisioning' },
    { value: 'PROV_RELO_COMPLETED',       label: 'PROV_RELO_COMPLETED',       source: 'Provisioning' },
    { value: 'PROV_RELO_CANCELLED',       label: 'PROV_RELO_CANCELLED',       source: 'Provisioning' },
    { value: 'PROV_REPO_COMPLETED',       label: 'PROV_REPO_COMPLETED',       source: 'Provisioning' },
    { value: 'PROV_REPO_CANCELLED',       label: 'PROV_REPO_CANCELLED',       source: 'Provisioning' },
    { value: 'PROV_SERVICE_SWAP',         label: 'PROV_SERVICE_SWAP',         source: 'Provisioning' },
    { value: 'PROV_IP_STATUS_CHANGE',     label: 'PROV_IP_STATUS_CHANGE',     source: 'Provisioning' },
    { value: 'IP_DEACTIVATED',            label: 'IP_DEACTIVATED',            source: 'IP_Change' },
    { value: 'IP_DETAILS_CHANGED',        label: 'IP_DETAILS_CHANGED',        source: 'IP_Change' }
];

export default class GtseTestHarness extends LightningElement {

    @track selectedCCSId;
    @track selectedCCS;
    @track eventSource = 'Ordering';
    @track eventType;
    @track payloadJson = '{}';
    @track lastResult;
    @track transitionLogsData = [];
    @track openConflictsData  = [];

    logColumns = [
        { label: 'Event Type',   fieldName: 'Event_Type__c' },
        { label: 'From State',   fieldName: 'From_Base_State__c' },
        { label: 'From Sub',     fieldName: 'From_Operational_Substate__c' },
        { label: 'To State',     fieldName: 'To_Base_State__c' },
        { label: 'To Sub',       fieldName: 'To_Operational_Substate__c' },
        { label: 'Action',       fieldName: 'Action_Taken__c' },
        { label: 'Conflict',     fieldName: 'Was_Conflict_Raised__c', type: 'boolean' },
        { label: 'Date',         fieldName: 'Transitioned_At__c', type: 'date',
          typeAttributes: { year: 'numeric', month: 'short', day: '2-digit',
                            hour: '2-digit', minute: '2-digit' } }
    ];

    conflictColumns = [
        { label: 'Type',        fieldName: 'Conflict_Type__c' },
        { label: 'Priority',    fieldName: 'Priority__c' },
        { label: 'Status',      fieldName: 'Status__c' },
        { label: 'Description', fieldName: 'Description__c' },
        { label: 'Detected',    fieldName: 'Detected_At__c', type: 'date',
          typeAttributes: { year: 'numeric', month: 'short', day: '2-digit',
                            hour: '2-digit', minute: '2-digit' } }
    ];

    get eventSourceOptions() {
        return [
            { label: 'Ordering',     value: 'Ordering' },
            { label: 'Provisioning', value: 'Provisioning' },
            { label: 'IP Change',    value: 'IP_Change' }
        ];
    }

    get filteredEventTypeOptions() {
        return ALL_EVENT_TYPES
            .filter(e => e.source === this.eventSource)
            .map(e => ({ label: e.label, value: e.value }));
    }

    get isFireDisabled() {
        return !this.selectedCCSId || !this.eventType;
    }

    get resultCardClass() {
        const base = 'slds-box slds-m-top_small';
        return this.lastResult && this.lastResult.success
            ? base + ' slds-theme_success'
            : base + ' slds-theme_error';
    }

    get resultStatusLabel() {
        return this.lastResult && this.lastResult.success ? 'Success' : 'Failed';
    }

    get actionsLabel() {
        return this.lastResult && this.lastResult.actions
            ? this.lastResult.actions.join(', ')
            : '';
    }

    get hasConflicts() {
        return this.openConflictsData && this.openConflictsData.length > 0;
    }

    get payloadPlaceholder() {
        return '{"effectiveDate":"2026-04-01","newRate":150.00}';
    }

    get hasLogs() {
        return this.transitionLogsData && this.transitionLogsData.length > 0;
    }

    handleCCSChange(event) {
        this.selectedCCSId = event.detail.recordId;
        this.lastResult    = null;
        if (this.selectedCCSId) {
            this.refreshAll();
        }
    }

    refreshAll() {
        this.loadCCSDetails();
        this.loadLogs();
        this.loadConflicts();
    }

    loadCCSDetails() {
        getCCSRecord({ ccsId: this.selectedCCSId })
            .then(data => { this.selectedCCS = data; })
            .catch(() => {});
    }

    loadLogs() {
        getTransitionLogs({ ccsId: this.selectedCCSId })
            .then(data => { this.transitionLogsData = data; })
            .catch(() => { this.transitionLogsData = []; });
    }

    loadConflicts() {
        getOpenConflicts({ ccsId: this.selectedCCSId })
            .then(data => { this.openConflictsData = data; })
            .catch(() => { this.openConflictsData = []; });
    }

    handleSourceChange(event) {
        this.eventSource = event.detail.value;
        this.eventType   = null;
    }

    handleEventTypeChange(event) {
        this.eventType = event.detail.value;
    }

    handlePayloadChange(event) {
        this.payloadJson = event.detail.value;
    }

    handleFireEvent() {
        let payloadObj = {};
        try {
            payloadObj = JSON.parse(this.payloadJson || '{}');
        } catch (e) {
            this.dispatchEvent(new ShowToastEvent({
                title: 'Invalid JSON', message: 'Payload must be valid JSON.', variant: 'error'
            }));
            return;
        }

        fireGTSEEvent({
            ccsId:       this.selectedCCSId,
            eventSource: this.eventSource,
            eventType:   this.eventType,
            payloadJson: JSON.stringify(payloadObj)
        })
        .then(result => {
            this.lastResult = result;
            this.refreshAll();
            this.dispatchEvent(new ShowToastEvent({
                title:   result.success ? 'Transition Applied' : 'Transition Rejected',
                message: result.success ? result.newState : result.errorMessage,
                variant: result.success ? 'success' : 'warning'
            }));
        })
        .catch(err => {
            this.lastResult = { success: false, errorMessage: err.body.message };
            this.dispatchEvent(new ShowToastEvent({
                title: 'Error', message: err.body.message, variant: 'error'
            }));
        });
    }
}
