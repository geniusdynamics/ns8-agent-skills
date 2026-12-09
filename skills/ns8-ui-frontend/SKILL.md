---
name: ns8-ui-frontend
description: Builds the Vue UI of an NS8 module - Settings and Status pages, the ns8-ui-lib task layer, Carbon components, validation error mapping, conditional setup wizards, marketplace/catalogue pages and i18n - following the official frontend-skills baseline. Use when adding or changing a module's ui/ folder.
---

# NS8 module UI (Vue + Carbon)

Read the official `frontend-skills` first: this skill only adds the NS8
module specifics. In the module corpus, most UIs are **Vue 2 + @carbon/vue +
@nethserver/ns8-ui-lib** (look at `ns8-graylog/ui` or `ns8-opensearch/ui`);
newer ones use the Vue 3 stack from `ns8-new-ui-starter-kit`. Follow the
version the module already ships - do not mix them.

## 1. Structure

```
ui/
├── package.json
├── vue.config.js
├── public/
│   ├── metadata.json          # name, description.en, categories, authors, docs, source
│   └── i18n/en/translation.json
└── src/
    ├── App.vue
    ├── main.js
    ├── router.js
    ├── components/            # wizard, modals, tables
    └── views/
        ├── Settings.vue
        └── Status.vue
```

Two views are the NS8 convention: **Settings** (configure-module) and
**Status** (what is running, the link to the app, the setup wizard when the
app is not initialized yet).

## 2. Talking to the backend

Use the `TaskService` and `UtilService` mixins of `@nethserver/ns8-ui-lib`
(the verified Vue 2 pattern in `ns8-graylog/ui`), never `fetch`/axios directly:

```js
import { TaskService, UtilService } from "@nethserver/ns8-ui-lib";

export default {
  mixins: [TaskService, UtilService],
  methods: {
    async getConfiguration() {
      const taskAction = "get-configuration";
      const eventId = this.getUuid();
      this.core.$root.$once(`${taskAction}-aborted-${eventId}`, this.getConfigurationAborted);
      this.core.$root.$once(`${taskAction}-completed-${eventId}`, this.getConfigurationCompleted);
      const res = await to(this.createModuleTaskForApp(this.instanceName, {
        action: taskAction,
        data: {},
        extra: { title: this.$t("action." + taskAction), eventId },
      }));
      const err = res[0];
      if (err) {
        console.error(`error creating task ${taskAction}`, err);
        this.error.getConfiguration = this.getErrorMessage(err);
      }
    },
    getConfigurationCompleted(taskContext, taskResult) {
      this.host = taskResult.output.host;
      // ... fill the form
    },
  },
};
```

- `get-configuration` runs when Settings mounts; fill the form from
  `taskResult.output`.
- `configure-module` follows the same shape: register handlers for
  `${taskAction}-aborted-${eventId}`, `-validation-failed-` and
  `-completed-` before calling `createModuleTaskForApp(this.instanceName, {...})`.
- In the validation-failed handler, iterate the returned array
  (`[{parameter, error, details}]`), set
  `this.error[parameter] = this.$t("settings." + error)`, and focus the first
  field (`this.focusElement(param)`).
- Never display a secret: show a hint
  (`runagent -m <id> cat state/passwords.env`), not the value.
- Disable the save button while loading, show success/error notifications,
  and reload the configuration after a save.

## 3. Components

Follow the module's existing stack. Verified in the corpus:

- **Vue 2 stack** (`ns8-graylog/ui`): Carbon components from `@carbon/vue` -
  `cv-form`, `cv-grid`, `cv-row`, `cv-column`, `cv-text-input`, `cv-toggle`,
  `cv-radio-group`, `cv-radio-button`, `cv-tile`, `cv-link` - plus the
  `ns8-ui-lib` mixins above.
- **Vue 3 stack** (`ns8-new-ui-starter-kit`): read the starter's own
  `package.json` and components before writing anything; do not mix it with
  the Vue 2 library.

Settings pattern (Vue 2):

```vue
<cv-form @submit.prevent="configureModule">
  <cv-text-input :label="$t('settings.host')" v-model.trim="host"
                 :invalid-message="$t(error.host)" />
  <cv-radio-group :vertical="true">
    <cv-radio-button :label="$t('settings.builtin')" value="builtin"
                     v-model="opensearchBackend" />
    <cv-radio-button :label="$t('settings.external')" value="external"
                     v-model="opensearchBackend" />
  </cv-radio-group>
  <cv-button kind="primary" :loading="loading.configureModule"
             @click="configureModule">
    {{ $t("common.save") }}
  </cv-button>
</cv-form>
```

Status pattern: the application URL, an "Open <app>" button
(`window.open`), and the running services from a read-only action - never
secrets.

## 4. Multi-site / multi-entity UI

When the backend supports several sites or instances (see
`ns8-multisite-dns`), the UI lists them in a `cv-data-table` with a status
badge (`active` / `suspended` / `stopped`) and per-row actions that call
`createModuleTaskForApp(this.instanceName, { action: "set-site-state",
data: { name, state }, extra: { title, eventId } })`. Always refresh the
list after the task completes and show the backend error, not a generic one.

## 5. Conditional setup wizards

Reference: `ns8-openbao/ui/src/components/SetupWizard.vue` (the full wizard,
opened from Status when the app is not initialized) and
`ns8-mail/ui/src/components/FirstConfigurationModal.vue`.

Model the wizard as data, not as duplicated markup:

```js
const STEPS = {
  new:  ["welcome", "web", "unseal", "directory", "notifications", "review", "done"],
  join: ["welcome", "web", "join", "notifications", "review", "done"],
};
// computed
steps() { return STEPS[this.setupMode] || STEPS.new; },
numberedSteps() { return this.steps.filter((s) => !["welcome", "done"].includes(s)); },
stepNumber() { return this.numberedSteps.indexOf(this.step) + 1; },
```

Rules:

- **One step list per mode**, one `step` string in `data`, and a computed
  `steps`: the template renders `v-if="step === '...'"` blocks, never its own
  copy of the order.
- **Conditional steps and fields** derive from state: initialized or not,
  new vs join, HA candidates available, a saved config (for example a transit
  unseal mode), user domains present. Same wizard, different path.
- **Validate before advancing** (`validateStep()` per step), and keep the
  user's input when they navigate back.
- **The next button's label depends on the step**: start / next / apply /
  finish. Disable previous and cancel while the final task runs; hide cancel
  on `done`.
- **Apply once**: the review step sends the whole payload in a single
  `configure-module` task, then waits for its events and moves to `done`
  with an outcome (`joined`, `self_initialized`, `initialize`, `initialized`).
- **Teach the CLI**: the done step shows the equivalent commands
  (`runagent -m <id> openbao-init`, recovery-key rotation) with copy buttons.
- Load the saved configuration before showing the steps: skeleton while
  loading, an inline error notification if it fails.

## 6. Marketplace / catalogue pages

Two real implementations, same architecture:

- `ns8-erpnext`: `list-marketplace-apps` (read-only action) fills the
  catalogue; `apps` and `erpSelectedModules` in `configure-module` are the
  desired state.
- `ns8-openbao`: the Plugins page, `list-plugins` + `configure-plugins`
  with the **complete list** of enabled plugins.

Rules:

1. **Catalogue is read-only**: a `list-*` action (reader role) returns the
   available entries. Installing is never an imperative "install" button:
   the UI sends the selected set to `configure-module` (or
   `configure-plugins`) which reconciles.
2. **The entry shape is the configure input shape**, so a selection can be
   passed through unchanged (`url`, `branch`, `app_name`, `title`).
3. **Treat the registry as untrusted**: the backend validates every field
   (regex, length), caps the response size and the timeout, and returns a
   graceful `{"apps": [], "error": "marketplace_unreachable"}` instead of
   failing the page.
4. **Compatibility is filtered server-side** (version ranges, Frappe
   version), not in the UI.
5. **Validate the selection**: every selected item must exist in the
   catalogue (`erpSelectedModules ⊆ apps`), and dependencies must be
   included (an app that requires another).
6. **UI states**: loading, error, empty ("nothing available for this
   version"), and the count of selected items. Escape anything rendered from
   the registry - never `v-html`.
7. **Removal is the same action** with the item absent - warn when removing
   something still in use (a plugin whose auth method is enabled must be
   disabled first, as OpenBao documents).

## 7. i18n

- Every string is a key in `public/i18n/en/translation.json`.
- Keep keys stable (Weblate translation memory, see `ns8-repo-publisher`).
- `common.*` for generic labels; `settings.*`, `status.*`, `wizard.*`,
  `error.*`.

## 8. Build and check

```bash
cd ui
yarn install
yarn build      # produces ui/dist, embedded by build-images.sh
yarn lint
```

- Pin the Node version the module's CI uses.
- `ui/dist` is built in CI, not committed (check `.gitignore`).
- `vue.config.js` sets the public path and any proxy for local dev.
- `metadata.json` is validated by `scripts/ns8-gate.mjs`.

## Checklist

- [ ] Follows the module's Vue version and starter kit.
- [ ] Backend calls only through `createModuleTaskForApp` + task events.
- [ ] Backend validation errors mapped to fields.
- [ ] No secret rendered; admin hint instead.
- [ ] Wizard: one step list per mode, conditional steps from state,
      per-step validation, one final action, CLI hints on done.
- [ ] Marketplace: read-only catalogue, declarative selection,
      selection validated against it, untrusted data escaped.
- [ ] All strings translated; keys stable.
- [ ] `yarn build` and `yarn lint` pass.
