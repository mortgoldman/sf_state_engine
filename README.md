# Ground Truth State Engine (GTSE) — Salesforce POC

A state machine that governs all status transitions for a **Contracted Charge Serial (CCS)** — the junction of a Contracted Charge and a Serialized Installed Product. Events arrive from three sources (Order Processing, Provisioning, IP Change). The engine validates the requested transition against the current composite state, executes defined actions (billing events, provisioning work orders), and routes inconsistencies to Conflict Resolution.

---

## Table of Contents

1. [Project Structure](#project-structure)
2. [Data Model](#data-model)
3. [State Machine](#state-machine)
4. [Event Catalog](#event-catalog)
5. [Prerequisites & Setup](#prerequisites--setup)
6. [Deploying to Salesforce](#deploying-to-salesforce)
7. [Running Tests](#running-tests)
8. [Using the REST API](#using-the-rest-api)
9. [Using the LWC Test Harness](#using-the-lwc-test-harness)
10. [How the Engine Works](#how-the-engine-works)
11. [Adding New Transitions](#adding-new-transitions)

---

## Project Structure

```
sf_state_engine/
├── sfdx-project.json                  ← SFDX project config (API v59)
├── .forceignore
├── README.md
└── force-app/main/default/
    ├── objects/
    │   ├── Contracted_Charge_Serial__c/   ← Core CCS object + 9 fields
    │   ├── State_Transition_Log__c/       ← Immutable audit trail
    │   ├── CCS_Schedule_Change__c/        ← Future-dated billing changes
    │   ├── Conflict_Resolution__c/        ← Conflict/inconsistency records
    │   ├── GTSE_Transition__mdt/          ← Custom Metadata Type (transition rules)
    │   ├── GTSE_Billing_Event__e/         ← Platform Event (billing actions)
    │   └── GTSE_Provisioning_Event__e/    ← Platform Event (provisioning actions)
    ├── customMetadata/
    │   └── GTSE_Transition.*.md-meta.xml  ← 24 transition rule records
    ├── classes/
    │   ├── GTSE_EventDTO.cls              ← Inbound event payload wrapper
    │   ├── GTSE_TransitionValidator.cls   ← MDT lookup + state validation
    │   ├── GTSE_AuditLogger.cls           ← Writes State_Transition_Log__c
    │   ├── GTSE_ConflictManager.cls       ← Creates Conflict_Resolution__c records
    │   ├── GTSE_ActionDispatcher.cls      ← Fires Platform Events
    │   ├── GTSE_Engine.cls                ← Main orchestrator (single + bulk)
    │   ├── GTSE_EventAPI.cls              ← @RestResource REST endpoint
    │   ├── GTSE_EventAPI_LWC.cls          ← @AuraEnabled methods for LWC
    │   ├── GTSE_Engine_Test.cls           ← Unit tests (one per transition)
    │   └── GTSE_BulkTransition_Test.cls   ← Volume tests (200 records)
    └── lwc/
        └── gtseTestHarness/               ← Interactive demo UI component
```

---

## Data Model

### `Contracted_Charge_Serial__c` (CCS)
The primary record the state engine manages.

| Field | Type | Description |
|---|---|---|
| `Name` | Auto Number | CCS-{0000} |
| `Base_State__c` | Picklist | `Nascent` \| `Active` \| `Terminated` |
| `Operational_Substate__c` | Picklist | `None` \| `Pending_Install` \| `Pending_Removal` \| `Pending_Swap` \| `Pending_Relo` \| `Pending_Repo` |
| `Composite_State__c` | Formula | `Base_State__c + " / " + Operational_Substate__c` (display only) |
| `Serialized_Unit_Id__c` | Text(18) | External ref to Installed Product |
| `Contract_Charge_Id__c` | Text(18) | External ref to Contracted Charge |
| `SKU__c` | Text(80) | Contracted SKU |
| `Site_Id__c` | Text(18) | Installed location ref |
| `Is_Conflicted__c` | Checkbox | Set `true` when a Conflict Resolution is raised |
| `Last_Transition_Event__c` | Text(100) | Last event type processed |

### `GTSE_Transition__mdt` (Custom Metadata)
Each record defines one valid state transition rule.

| Field | Description |
|---|---|
| `From_Base_State__c` | Starting base state (or `*` for wildcard) |
| `From_Operational_Substate__c` | Starting substate (or `*` for wildcard) |
| `Event_Source__c` | `Ordering` \| `Provisioning` \| `IP_Change` |
| `Event_Type__c` | Event key from the Event Catalog |
| `To_Base_State__c` | Target base state (or `*` to preserve current) |
| `To_Operational_Substate__c` | Target substate (or `*` to preserve current) |
| `Billing_Action__c` | Billing action code (fires a `GTSE_Billing_Event__e`) |
| `Provisioning_Action__c` | Provisioning action code (fires a `GTSE_Provisioning_Event__e`) |
| `Raise_Conflict__c` | If checked, creates a `Conflict_Resolution__c` record |
| `Is_Valid__c` | Master enable/disable switch for the rule |

### `State_Transition_Log__c`
Immutable audit record written after every processed event (success or failure).

### `CCS_Schedule_Change__c`
Child records representing future-dated billing schedule changes (rate change, price uplift, ownership transfer). Created automatically by the engine for relevant event types.

### `Conflict_Resolution__c`
Created whenever the engine detects an invalid transition or a rule flags `Raise_Conflict__c = true`. Priority is auto-assigned: `Link_Break`/`Invalid_Transition` → High, `Cancelled_WO_Conflict`/`Detail_Mismatch` → Medium.

### Platform Events
- **`GTSE_Billing_Event__e`** — published when a billing action is triggered
- **`GTSE_Provisioning_Event__e`** — published when a provisioning action is triggered

Downstream subscribers (billing systems, provisioning systems) consume these events asynchronously.

---

## State Machine

### States

```
Nascent ──────────────────────────────────────────► Active ──────────────────────► Terminated
   │                                                   │                                │
   │  ORDER_INSTALL_WITH_PROV                          │  ORDER_CANCEL_WITH_REMOVAL     │
   ▼                                                   ▼                                ▼
Nascent/Pending_Install ──PROV_INSTALL_DONE──► Active/None              Terminated/Pending_Removal
                                                   │                         │
                                               ORDER_SWAP              PROV_REMOVAL_COMPLETED
                                               ORDER_RELO                    │
                                               ORDER_REPO                    ▼
                                                   │                  Terminated/None
                                                   ▼
                                          Active/Pending_Swap|Relo|Repo
```

### Valid Composite States

| Base State | Operational Substate |
|---|---|
| Nascent | None |
| Nascent | Pending_Install |
| Active | None |
| Active | Pending_Swap |
| Active | Pending_Relo |
| Active | Pending_Repo |
| Terminated | None |
| Terminated | Pending_Removal |

### Wildcard Transitions
`ORDER_TRANSFER_OWNERSHIP` and `ORDER_TRANSFER_CONTRACT` match any starting state (`*`) and preserve the existing base state and substate. These support merge/split scenarios without requiring a Terminated intermediate state.

### Collapse Rules (POC)
If a conflicting event arrives on a CCS already in a substate, the engine remaps it:
- `Nascent/Pending_Install + ORDER_SWAP` → treated as `ORDER_INSTALL_WITH_PROV`
- `Nascent/Pending_Install + ORDER_RELO` → treated as `ORDER_INSTALL_WITH_PROV`
- `Nascent/Pending_Install + ORDER_REPO` → treated as `ORDER_INSTALL_WITH_PROV`

---

## Event Catalog

| Event Type Key | Source | Description |
|---|---|---|
| `ORDER_INSTALL_WITH_PROV` | Ordering | Booked order requiring provisioning |
| `ORDER_INSTALL_NO_PROV` | Ordering | Booked order, no provisioning needed |
| `ORDER_CANCEL_WITH_REMOVAL` | Ordering | Firm cancel with physical removal |
| `ORDER_CANCEL_NO_REMOVAL` | Ordering | Firm cancel, asset stays in place |
| `ORDER_SWAP` | Ordering | Swap order booked |
| `ORDER_RELO` | Ordering | Relocation order booked |
| `ORDER_REPO` | Ordering | Repossession order booked |
| `ORDER_PRICE_UPLIFT` | Ordering | Price uplift — creates schedule change |
| `ORDER_RATE_CHANGE` | Ordering | Rate change — creates schedule change |
| `ORDER_TRANSFER_OWNERSHIP` | Ordering | Transfer of ownership (wildcard) |
| `ORDER_BUYOUT` | Ordering | Buyout |
| `ORDER_TRANSFER_CONTRACT` | Ordering | Transfer to new contract (wildcard) |
| `PROV_REMOVAL_COMPLETED` | Provisioning | Removal work order completed |
| `PROV_REMOVAL_CANCELLED` | Provisioning | Removal work order cancelled (raises CR) |
| `PROV_SWAP_COMPLETED` | Provisioning | Swap work order completed |
| `PROV_SWAP_CANCELLED` | Provisioning | Swap work order cancelled |
| `PROV_RELO_COMPLETED` | Provisioning | Relocation work order completed |
| `PROV_RELO_CANCELLED` | Provisioning | Relocation work order cancelled |
| `PROV_REPO_COMPLETED` | Provisioning | Repossession work order completed |
| `PROV_REPO_CANCELLED` | Provisioning | Repossession work order cancelled |
| `PROV_SERVICE_SWAP` | Provisioning | Non-CPQ service swap |
| `PROV_IP_STATUS_CHANGE` | Provisioning | Non-CPQ WO with IP status change |
| `IP_DEACTIVATED` | IP_Change | IP deactivated — always raises CR |
| `IP_DETAILS_CHANGED` | IP_Change | IP details changed |

---

## Prerequisites & Setup

1. **Node.js** v18+ (for Salesforce CLI)
2. **Salesforce CLI** (`sf` v2):
   ```bash
   npm install --global @salesforce/cli
   sf --version   # should show @salesforce/cli/2.x.x
   ```
3. A **free Salesforce Developer Edition org**: https://developer.salesforce.com/signup

---

## Deploying to Salesforce

### 1. Authenticate

```bash
sf org login web --alias gtse-dev
```

This opens your browser. Log in to your Developer Edition org. Once authenticated:

```bash
sf org list   # confirm gtse-dev appears
```

### 2. Deploy all metadata

```bash
sf project deploy start --source-dir force-app --target-org gtse-dev --wait 20
```

This deploys in order:
- Custom objects and fields
- Custom Metadata Type definition and all 24 transition rules
- Platform Event definitions
- All 9 Apex classes
- LWC component

A successful deploy outputs:
```
Status: Succeeded
Components: 93/93 (100%)
```

### 3. Open the org

```bash
sf org open --target-org gtse-dev
```

---

## Running Tests

### Run all GTSE tests

```bash
sf apex run test \
  --class-names GTSE_Engine_Test,GTSE_BulkTransition_Test \
  --target-org gtse-dev \
  --result-format human \
  --wait 10
```

### Run all local tests (org-wide)

```bash
sf apex run test --test-level RunLocalTests --target-org gtse-dev --wait 20
```

### What the tests cover

**`GTSE_Engine_Test`** — 22 test methods:
- One method per transition row in the state table
- Asserts correct `To_Base_State__c` and `To_Operational_Substate__c` after each event
- Asserts audit log written (`State_Transition_Log__c`)
- Asserts Platform Events published (via `Test.getEventBus()`)
- Asserts invalid transitions (wrong starting state) create a `Conflict_Resolution__c` record and leave CCS unchanged

**`GTSE_BulkTransition_Test`** — 3 volume test methods:
- `test_Bulk200ValidTransitions` — 200 CCS records, all valid events, single transaction
- `test_Bulk150Valid50Invalid` — 150 valid + 50 intentionally invalid events mixed; verifies partial failure handling
- `test_Bulk200_GovernorLimits` — validates no SOQL/DML/CPU governor limits are breached

---

## Using the REST API

The engine exposes a REST endpoint at `/services/apexrest/gtse/event`.

### Single event

```bash
curl -X POST \
  https://YOUR_ORG.my.salesforce.com/services/apexrest/gtse/event \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "ccsId":       "a01XXXXXXXXXXXXXXX",
    "eventSource": "Ordering",
    "eventType":   "ORDER_INSTALL_NO_PROV",
    "payload":     {}
  }'
```

**Success response:**
```json
{
  "success":    true,
  "ccsId":      "a01XXXXXXXXXXXXXXX",
  "newState":   "Active / None",
  "actions":    ["DELIVER_NEW_CHARGES"],
  "conflictId": null,
  "errorMessage": null
}
```

**Failure response (invalid transition):**
```json
{
  "success":      false,
  "newState":     "Nascent / None",
  "actions":      [],
  "conflictId":   "a02XXXXXXXXXXXXXXX",
  "errorMessage": "Invalid transition: no rule matches state [Nascent / None] for event [PROV_REMOVAL_COMPLETED]"
}
```

### Bulk events (up to 200)

```bash
curl -X POST \
  https://YOUR_ORG.my.salesforce.com/services/apexrest/gtse/event \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "events": [
      { "ccsId": "a01AAA", "eventSource": "Ordering",      "eventType": "ORDER_SWAP",      "payload": {} },
      { "ccsId": "a01BBB", "eventSource": "Provisioning",  "eventType": "PROV_RELO_COMPLETED", "payload": {} },
      { "ccsId": "a01CCC", "eventSource": "IP_Change",     "eventType": "IP_DETAILS_CHANGED",  "payload": {} }
    ]
  }'
```

**Bulk response:**
```json
{
  "results": [
    { "success": true,  "ccsId": "a01AAA", "newState": "Active / Pending_Swap", "actions": ["CREATE_SWAP_WO"] },
    { "success": true,  "ccsId": "a01BBB", "newState": "Active / None",         "actions": ["DELIVER_REVISED_CHARGES"] },
    { "success": false, "ccsId": "a01CCC", "errorMessage": "Invalid transition..." }
  ]
}
```

### Payload fields (optional, event-specific)

| Field | Events | Description |
|---|---|---|
| `effectiveDate` | Rate/price events | ISO date string e.g. `"2026-04-01"` |
| `newRate` | Rate/price events | Decimal e.g. `150.00` |

---

## Using the LWC Test Harness

### Step 1 — Open your org

```bash
sf org open --target-org gtse-dev
```

This launches a browser window logged in to the org.

### Step 2 — Create at least one CCS record

The harness needs CCS records to work with. The quickest way is through the Object Manager tab:

1. Click the **App Launcher** (9-dot grid, top-left) → search for **Contracted Charge Serial** → click it
2. Click **New**
3. Set:
   - **Base State**: `Nascent`
   - **Operational Substate**: `None`
   - Any values for SKU, Site Id, etc. (or leave blank)
4. Click **Save**

Repeat to create records in other starting states (`Active / None`, `Terminated / Pending_Removal`) if you want to test multiple transitions.

> **Tip:** You can also create records via the REST API or the Developer Console — see the bulk curl example in [Using the REST API](#using-the-rest-api).

### Step 3 — Create a Lightning App Page

1. Click the **Setup** gear (top-right) → **Setup**
2. In the Quick Find box, type `Lightning App Builder` and click it
3. Click **New**
4. Select **App Page** → click **Next**
5. Give the page a name, e.g. `GTSE Demo` → click **Next**
6. Choose any layout (e.g. **One Region**) → click **Done**

### Step 4 — Add the component to the page

1. In the Lightning App Builder canvas, find the component panel on the left side
2. Under **Custom** (scroll down past the Standard components), you will see **Gtse Test Harness**
3. Drag it onto the canvas (drop it into the main region)
4. Click **Save** (top-right of the builder)

### Step 5 — Activate the page

After saving, a dialog appears asking how to activate the page:

1. Click **Activate**
2. On the **App Default** tab, click **Add page to app** → pick any app (e.g. **Sales**) → click **Add Page** → **Save**
   - Alternatively, on the **Org Default** tab you can make it the default for all apps
3. Click **Save** to close the activation dialog
4. Click **Back** (top-left arrow) to exit the builder

### Step 6 — Open the page

1. Click the **App Launcher** (9-dot grid)
2. Search for and open whichever app you added the page to (e.g. **Sales**)
3. In the app's navigation bar, click the tab named **GTSE Demo**
   - If it doesn't appear, click the **pencil icon** next to the nav bar → add **GTSE Demo** to the items → save
4. The GTSE Test Harness is now live

### Using the harness

The component has five panels:

**1. Select a CCS Record**
- Use the search box to find a CCS record by name
- The current composite state and last event are displayed below

**2. Fire an Event**
- Choose **Event Source**: Ordering, Provisioning, or IP Change
- The **Event Type** dropdown filters automatically to show only events for the selected source
- Optionally add a **JSON payload** (for rate/price events)
- Click **Fire Event**

**3. Result**
- Green box = successful transition; shows new composite state and actions dispatched
- Red box = rejected transition; shows error message and conflict record ID

**4. Recent Transition Log**
- Last 10 `State_Transition_Log__c` records for the selected CCS
- Shows from/to states, event type, actions taken, and whether a conflict was raised

**5. Open Conflicts**
- All `Conflict_Resolution__c` records in `Open` status for the selected CCS
- Shows type, priority, description, and detection timestamp

---

## How the Engine Works

```
Inbound Event (REST / Apex / Bulk)
         │
         ▼
GTSE_Engine.processEvent(s)
    │
    ├─ 1. Query CCS records FOR UPDATE (row lock)
    │
    ├─ 2. GTSE_TransitionValidator.validate()
    │       ├─ Apply collapse map (e.g. swap on Nascent → install)
    │       ├─ Query GTSE_Transition__mdt WHERE Event_Type__c = ?
    │       └─ Match: exact state first, then wildcard (*)
    │
    ├─ 3a. [Invalid] → GTSE_ConflictManager.raiseConflict(Invalid_Transition)
    │                   + log + return failure result
    │
    ├─ 3b. [Valid] → Apply To_Base_State__c / To_Operational_Substate__c to CCS
    │
    ├─ 4. GTSE_ActionDispatcher.dispatch()
    │       ├─ Queue GTSE_Billing_Event__e     (if Billing_Action__c set)
    │       ├─ Queue GTSE_Provisioning_Event__e (if Provisioning_Action__c set)
    │       └─ Insert CCS_Schedule_Change__c   (for rate/uplift/contract events)
    │
    ├─ 5. GTSE_ConflictManager (if Raise_Conflict__c = true on rule)
    │
    ├─ 6. Bulk DML: update CCS records, insert audit logs, insert CRs
    │
    └─ 7. GTSE_ActionDispatcher.flush() → EventBus.publish() all queued events
```

All DML is batched — a bulk call of 200 events uses a fixed number of SOQL queries and DML statements regardless of record count.

---

## Adding New Transitions

1. Create a new `.md-meta.xml` file in `force-app/main/default/customMetadata/` following the naming pattern:
   ```
   GTSE_Transition.<ShortDescriptiveName>.md-meta.xml
   ```
   The `<ShortDescriptiveName>` part must be **40 characters or fewer**.

2. Copy an existing record file and update the field values.

3. Deploy:
   ```bash
   sf project deploy start \
     --source-dir force-app/main/default/customMetadata \
     --target-org gtse-dev \
     --wait 5
   ```

4. No Apex code changes required — the validator picks up new rules automatically.

To **disable** a rule without deleting it, set `Is_Valid__c` to `false` in the metadata record and redeploy.
