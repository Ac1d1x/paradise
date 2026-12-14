# Runtime Module Ownership

BASS keeps four maintenance layers inside one Flutter package. Dependencies
point downward only; `Store` is the composition root and UI facade, never a
dependency of a runtime module.

```text
[Layer 4] UI and app shell
  lib/ui/**  +  lib/data/store.dart  +  lib/app_bootstrap.dart
        |
        v
[Layer 3] Feature domains, mutually isolated
  lib/data/human/   lib/data/backup/
        |
        v
[Layer 2] Runtime engines
  lib/data/ai/   lib/data/workspace/   lib/data/conversation/   lib/data/mcp/
        |
        v
[Layer 1] Foundation
  lib/data/db.dart, models.dart, observable.dart, skills/, world_book/,
  storage_report.dart, lib/core/
```

## Ownership

| Area | Entry point | Owns |
| --- | --- | --- |
| Composition facade | [`Store`](../../lib/data/store.dart) | Construction of domain services, UI-facing forwarding, persistence flushes, and reply-path selection. It does not own chat/persona/settings/trace implementations. |
| Conversation domain | [`ChatController`](../../lib/data/conversation/chat_controller.dart), [`TraceStore`](../../lib/data/conversation/trace_store.dart) | Chat and message CRUD, drafts, unread and persistence scheduling; tool trace rows and pending write reviews. |
| Persona and settings | [`PersonaStore`](../../lib/data/persona/persona_store.dart), [`StoreSettings`](../../lib/data/settings/store_settings.dart) | Persona cards, templates, user identity and preferences; app-wide settings exposed to the facade. |
| Shared reply runtime | [`tool_loop.dart`](../../lib/data/conversation/tool_loop.dart), [`loop_events.dart`](../../lib/data/conversation/loop_events.dart), [`loop_compaction.dart`](../../lib/data/conversation/loop_compaction.dart), [`tool_concurrency.dart`](../../lib/data/conversation/tool_concurrency.dart), [`reply_pipeline.dart`](../../lib/data/conversation/reply_pipeline.dart), [`reply_sink.dart`](../../lib/data/conversation/reply_sink.dart), [`capability_assembler.dart`](../../lib/data/conversation/capability_assembler.dart), [`card_tool.dart`](../../lib/data/conversation/card_tool.dart), [`clock_tool.dart`](../../lib/data/conversation/clock_tool.dart), [`mcp_tool.dart`](../../lib/data/conversation/mcp_tool.dart), [`schema_compactor.dart`](../../lib/data/conversation/schema_compactor.dart), [`generation_tools.dart`](../../lib/data/conversation/generation_tools.dart) | One multi-pass kernel shared by both reply paths, plus `HTool`, permissions, and approval. `tool_loop` owns only protocol ordering, context governance, read-only concurrency, steering, wrap-up and structured events; it knows nothing about bubbles or typing. `reply_pipeline.dart` is the only app call point for `runToolLoop`, and `ReplySink` is the only output seam: standard replies use `StreamReplySink`, companion replies use `HumanReplySink`. `CapabilityAssembler` is the only place that turns the five peer switches into tools and static prompt blocks; it has zero back edges. The shared `send_card`, `clock`, `ask`, `fetch_url`, progressive `mcp` and generation tools live here so the two pipelines cannot drift. `StoreChatHost` maps `McpHub` straight into `McpToolEntry` / `McpServerSummary`; no intermediate Agent wrapper exists. |
| Human companion domain | [`CompanionConversation`](../../lib/data/human/companion_conversation.dart), [`CompanionEngine`](../../lib/data/human/companion_engine.dart) | Persona context, humanized streaming and pacing, memory, reminders, and proactive turns. It is split into two internal submodules: [`engine/`](../../lib/data/human/engine/) owns bubble splitting, read/typing rhythm, interrupts, presence, the unified proactive engine/queue and live context, and **never imports `tools/`**; [`tools/`](../../lib/data/human/tools/) owns the three domain tools (`memory`, `schedule`, `chat_action`) plus their static prompt. `HumanRunState` is the per-run environment and `HumanReplySink` is the only bubble/typing writer. The engine switch and the companion-tool sub-switch are independent. The prompt is cache-stable system rules plus a per-turn live block attached to the user turn. |
| MCP transport | [`mcp_client.dart`](../../lib/data/mcp/mcp_client.dart) | JSON-RPC transport, tool discovery and calls. It is a leaf: no UI, Store, conversation, human, agent or workspace imports. The progressive `mcp_tool.dart` wrapper belongs to the conversation layer instead. |
| Workspace runtime | [`ConversationWorkspace`](../../lib/data/workspace/conversation_workspace.dart) | Alpine/proot session lifecycle, path resolution, the four modern tools (`exec_command`, `write_stdin`, `apply_patch`, `view_image`), write review, and trace metadata. |
| Backup domain | [`backup_module.dart`](../../lib/data/backup/backup_module.dart) | Archive format, snapshot mapping, automatic backup, local and remote transport. [`BackupHost`](../../lib/data/backup/backup_host.dart) is the only Store-facing port. |
| AI upstream | [`ConversationModel`](../../lib/data/ai/conversation_model.dart), [`ConversationCompaction`](../../lib/data/ai/conversation_compaction.dart) | Model selection, the three Pi-aligned wire protocols, fallback, request diagnostics, and context-window compaction. |

## Dependency Rules

- Layer 2 engines (`ai`, `workspace`, `conversation`, `mcp`) never import UI, `Store`,
  feature domains, or backups. Layer 3 feature domains never import UI or
  `Store`. The retired `lib/data/agent/` wrapper must not return, and neither
  must an empty `lib/data/infrastructure/` placeholder.
- Only `lib/data/store.dart` may own `part` files. The Store is deliberately
  part-free and composes modules with explicit constructor injection.
- A reply engine consumes `ConversationModel`, not a provider, route plan,
  credential pool, or wire adapter. Use a fake model for turn-level tests.
- Tools cross mode boundaries as `HTool` values. The shared executor applies
  permission and approval before invoking a tool. Workspace execution checks
  the binding and tool availability again and keeps diff metadata out of model
  results.
- The tool surface is "resident body + pluggable packs": `send_card`, `ask`,
  `clock_tool.dart`'s `get_time`, optional `fetch_url` and `read_skill` are
  resident;
  the workspace four-pack, the progressive `mcp` wrapper and generation tools
  are mounted only when their session or config is ready. When a workspace is
  bound, the assembled surface drops `get_time` and `fetch_url`, and workspace
  tools replace the need for a separate `send_file` path.
- Companion tools are `memory`, `schedule` and `chat_action`, mounted only in
  companion mode when `human.settings.enabled` **and**
  `human.settings.toolsEnabled` are both on. The sub-switch is independent:
  turning it off leaves a zero-tool companion that still uses the persona
  engine. `schedule` is trimmed further when proactive messages are off.
  Retired per-action tools never return to the table.
- `lib/data/human/engine/` and `lib/data/human/tools/` only meet in the
  composition layer (`companion_engine.dart` / `companion_conversation.dart`).
  A source import from engine to tools is an architecture failure, not a style
  issue.
- `lib/data/human/engine/human_engine_prompt.dart` owns the static output
  contract and names no tool. Bubble splitting is plain newline only; the
  prompt never asks the model for `<i-br>` tags or timing numbers.
  `lib/data/human/tools/human_tools_prompt.dart`
  owns the optional static tool guidance and the ID-ordered sticker catalogue
  (whose bytes stay stable across usage and favorite changes). The live clock,
  status, memory recall, schedule queue, recent sticker ids and interrupt notes
  are appended to the latest user turn as `[LIVE CONTEXT — refreshed this turn]`
  (`ephemeral: true`), never rewritten into the system prompt, so the provider
  can reuse the same cached prefix for consecutive turns.
- The world book has two lanes. `constant == true` entries own the static
  system slots (`beforeChar`, `afterChar`, `bottomNote`) through
  `WorldContext.staticTextFor`. Key-triggered non-constant entries outside
  explicit `atDepth` are appended to the newest user turn as
  `[WORLD LORE — triggered this turn]` through `dynamicTriggerText`; they never
  rewrite the system prefix. One reply evaluates the world once and reuses the
  same context for the static slots, the dynamic tail and depth injections
  (including after compaction). The probability seed follows actual non-service
  message turns, so it also moves when the human engine is off.
- `buildAvailableSkillsFragment` may choose the top twenty by `useCount`, but
  always prints the retained ids in lexicographic `id` order. A `read_skill`
  call that bumps popularity therefore cannot reorder the cached system
  prefix.
- The MCP transport is a leaf below the conversation layer. `hub.dart` may hold
  a client for configuration and UI pages may edit its settings, but
  `lib/data/mcp/**` imports nothing from features, Store, UI or conversation.
  The progressive `mcp` tool wrapper lives in `conversation/mcp_tool.dart`.
- Generation tools (image, speech, video) also belong to
  `conversation/generation_tools.dart`. They may use AI/config/core services,
  but never UI, Store, human, agent, workspace or backup.
- The five capability modules are peer switches inside
  `CapabilitySwitches`: base tools, humanized engine (with its own tool
  sub-switch), workspace, MCP and skills. None implies another. With every
  module off and no generation tool configured, the assembler returns zero
  tools and an empty capability prompt.
- The unified process-details model (`showProcessDetails` +
  `showThinking` / `showToolCalls`) only controls what the user sees. It never
  gates tool availability. Both pipelines read the same `showThinkingFor` /
  `showToolCallsFor` methods; confirmations and ask polls remain visible when
  traces are hidden.
- `reply_pipeline.dart` is the only app call point for `runToolLoop`.
  `ReplySink` is the only output seam: `StreamReplySink` streams standard
  single-bubble replies, while `HumanReplySink` owns bubble splitting, first
  bubble delays, inter-bubble gaps, typing simulation and the interrupted-run
  footer. Neither path may grow a second loop or a second reply writer.
- The Agent Loop is request-scoped and deliberately has no anti-early-stop
  pass and no call-count fuse. A model that stops calling tools is finished.
  The only repeated-call guard is a soft note appended after three identical
  calls return the same error; successful polling such as `write_stdin` never
  triggers it. The real ceiling remains the user's `maxPass`, followed by one
  tools-free wrap-up pass that asks for an honest summary.
- `loop_compaction.dart` keeps `baseTurnCount` and reattaches the in-flight
  assistant/tool turns after storage history is rebuilt, so compaction cannot
  erase the tool result the model just produced. Stage-1 micro compaction folds
  only old results (older than the newest two tool rounds) and preserves
  call ids, names and ordering.
- `tool_concurrency.dart` is a small read-only allow-list. Adjacent safe calls
  may run with `Future.wait`; writes, interactive calls and anything needing
  approval are serial barriers. Results always return in the model's order.
- Steering is a run-scoped queue on `ConversationRun`. While the loop is
  steerable (it has tool calls in flight), a new user message is persisted and
  queued instead of cancelling the run. The loop skips unexecuted calls with a
  valid result, injects the message as a user turn, and continues. Outside a
  tool phase, the human path still uses `humanInterrupt`.
- `BrParser` treats every plain newline as a bubble break, except inside code
  fences/inline code and across Markdown table rows. `resetForNextPass()` clears
  fence, inline, newline, half-tag and table state between passes. Pause length
  is engine-owned: `HumanSettings.pauseMode` selects by-length estimation or the
  fixed `brDefaultMs`; old `<i-br...>` residue is stripped silently.
- The companion's feel is a small set of live parameters plus modern presets
  (`natural`, `crisp`, `gentle`, `custom`). Retired pseudo-psychology
  (`temper`, `typoProb`, `particleProb`, `splitProb`, `annoyScore`,
  `humanScore`, `satisfaction`, life entries and the unbounded
  `mood`/`affection`/`energy` injections) is not read or written again; old
  JSON keys are ignored silently during migration.
- The fake wallet ledger is retired. Transfers and red packets are rendered
  purely as interactive cards (`transferCards`), with no balance, price or
  transaction mutation. The legacy `h_wallet` string survives only as an
  opaque value in backup export/import so old archives round-trip.
- Memory rows carry an optional `chatId`: `null` is the global user profile,
  otherwise the row belongs to one role. Old rows without the field read as
  global. The memory page filters by all roles, global profile or one chat.
- `proactive_engine.dart` (heartbeat and gates) and `proactive_queue.dart`
  (persisted tasks) are the only wake implementation. Types collapsed to
  `reminder`, `greeting` and `checkin`; old persisted types fold on load.
  A user message only cancels the same chat's checkin/followup, never an
  explicit reminder. Inbound debounce (`inboundDebounceMs`, default 1500 ms)
  lets consecutive user messages land first and issue one model request.
- The discrete relationship stage is a static system-prefix sentence
  (`stranger` / `acquaintance` / `close`). Stage mode and persona cards remain
  user-controlled, but stage text never moves into the per-turn live block.
- `backup/` receives an export callback and read-reliability status through
  `BackupHost`; it never reaches into Store state. A partial load cannot replace
  an automatic backup; a deliberate manual export remains available.

## Machine Gates

`test/architecture_boundary_test.dart` scans source `import` / `export` /
`part` statements and enforces these rules:

1. `lib/data/ai/**` does not reach UI, Store, workspace, human, agent, or backup.
2. `lib/data/workspace/**` does not reach UI, Store, human, agent, or backup.
3. `lib/data/conversation/**` does not reach UI, Store, human, or agent.
4. `lib/data/human/**` never reaches the retired `lib/data/agent/**` layer.
5. Only `store.dart` may be a `part` owner, and Store itself must not use `part`.
6. The retired `workspace/host_file_tools.dart` stays deleted while
   `workspace_errors.dart` and `file_preview_sniff.dart` remain present.
7. `lib/data/human/engine/**` never imports `lib/data/human/tools/**`.
8. `lib/data/conversation/capability_assembler.dart` has no edge into UI,
   `Store`, human, agent or workspace.
9. `lib/data/mcp/**` is a leaf: no edge into UI, `Store`, conversation, human,
   agent, workspace or backup.
10. `generation_tools.dart` lives only in `lib/data/conversation/` and has no
    edge into UI, `Store`, human, agent, workspace or backup.
11. Only `reply_pipeline.dart` calls `runToolLoop`; no file under
    `lib/data/human/**` may call or import the loop directly.
12. Shared conversation files (`card_tool`, `mcp_tool`, `schema_compactor`,
    `tikz_guard`, `capability_assembler`, the four loop modules,
    `generation_tools`, `reply_pipeline`, `reply_sink`) do not import human,
    UI or `Store`.
13. `lib/data/agent/agent_mode.dart` and the empty `lib/data/agent/` and
    `lib/data/infrastructure/` directories stay absent.
14. `lib/data/conversation/clock_tool.dart` depends only on `reply_tool.dart`
    and has no feature, UI or Store edge.

`test/architecture_budget_test.dart` adds the size and placement ratchet:

| File | Budget |
| --- | --- |
| `lib/data/store.dart` | <= 700 lines (currently 630) |
| `lib/data/human/companion_conversation.dart` | <= 300 lines (currently 100) |
| `lib/data/human/companion_engine.dart` | <= 850 lines (currently 724) |
| every `lib/data/human/engine/*.dart` | <= 400 lines |
| every `lib/data/human/tools/*.dart` | <= 250 lines |
| `lib/data/conversation/tool_loop.dart` and the loop helpers (`loop_events.dart`, `loop_compaction.dart`, `tool_concurrency.dart`) | <= 350 lines each (tool_loop currently 335) |
| `lib/data/conversation/clock_tool.dart` | <= 60 lines (currently 44) |
| `lib/data/backup*` at the data root | forbidden |
| retired `send_image`, `send_video`, `adjust_rating`, `list_scheduled`, `pin_message`, `edit_message`, `send_typo` | forbidden in `human/tools/` |
| `card_tool.dart`, `mcp_tool.dart`, `schema_compactor.dart`, `capability_assembler.dart` | only in `lib/data/conversation/` |

`test/architecture_boundary_test.dart` additionally keeps the shared tool
files in the conversation layer and checks they have no edge into `human`,
`ui` or `store.dart`.

## Verification

- Companion and shared replies: `companion_conversation_test.dart`,
  `plain_reply_module_test.dart` (now tests `runReplyPipeline`),
  `tool_loop_upgrade_test.dart`,
  `segmented_test.dart`, `steering_test.dart`, `sse_stop_test.dart`,
  `tool_surface_test.dart`.
- Agent and tool permissions: `shared_tools_test.dart`, `agent_test.dart`,
  `ask_test.dart`, `tool_schema_test.dart`, `progressive_mcp_tool_test.dart`,
  `card_tool_test.dart`, `schema_compactor_test.dart`.
- Prompt cache and tool switches: `companion_conversation_test.dart`,
  `cot_history_test.dart`, `capability_assembler_test.dart`,
  `process_details_test.dart`, `tool_surface_test.dart`.
- Settings layout: `settings_layout_test.dart`, `tools_count_test.dart`,
  `human_pause_ui_test.dart`, `human_settings_ui_test.dart`,
  `workspace_ui_test.dart`.
- Workspace and backups: `conversation_workspace_test.dart`,
  `workspace_shell_test.dart`, `backup_store_test.dart`, `auto_backup_test.dart`.
- Upstream: `conversation_model_test.dart`, `conversation_compaction_test.dart`,
  `ai_chain_failover_test.dart`.
- Architecture: `architecture_boundary_test.dart`,
  `architecture_budget_test.dart`.
