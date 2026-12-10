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
  lib/data/agent/   lib/data/human/   lib/data/backup/
        |
        v
[Layer 2] Runtime engines
  lib/data/ai/   lib/data/workspace/   lib/data/conversation/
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
| Conversation domain | [`ChatController`](../../lib/data/conversation/chat_controller.dart), [`TraceStore`](../../lib/data/conversation/trace_store.dart) | Chat and message CRUD, drafts, unread and persistence scheduling; Agent/tool trace rows and pending write reviews. |
| Persona and settings | [`PersonaStore`](../../lib/data/persona/persona_store.dart), [`StoreSettings`](../../lib/data/settings/store_settings.dart) | Persona cards, templates, user identity and preferences; app-wide settings exposed to the facade. |
| Shared reply runtime | [`tool_loop.dart`](../../lib/data/conversation/tool_loop.dart), [`plain_reply.dart`](../../lib/data/conversation/plain_reply.dart), [`card_tool.dart`](../../lib/data/conversation/card_tool.dart), [`mcp_tool.dart`](../../lib/data/conversation/mcp_tool.dart), [`schema_compactor.dart`](../../lib/data/conversation/schema_compactor.dart) | One multi-pass `runPass -> executeReplyTool -> compact/retry` kernel shared by both reply paths, plus `HTool`, permissions, and approval. The shared `send_card` and progressive `mcp` tools live here so Agent and companion cannot drift. |
| Human companion domain | [`CompanionConversation`](../../lib/data/human/companion_conversation.dart), [`CompanionEngine`](../../lib/data/human/companion_engine.dart), [`human_prompt.dart`](../../lib/data/human/human_prompt.dart) | Persona context, humanized streaming and pacing, memory, reminders, and proactive turns. The companion tool surface is three domain tools under [`human/tools/`](../../lib/data/human/tools/) (`memory`, `schedule`, `chat_action`) plus the shared `send_card`. The prompt is split into a cache-stable static rule block and a per-turn live block attached to the user turn. |
| Personal assistant Agent | [`AgentMode`](../../lib/data/agent/agent_mode.dart) | Agent prompt rules and the built-in tool catalog. It receives the shared `send_card`, the progressive `mcp` wrapper, workspace, skill and generation tools through explicit inputs; it has no workspace runtime or provider client. |
| Workspace runtime | [`ConversationWorkspace`](../../lib/data/workspace/conversation_workspace.dart) | Alpine/proot session lifecycle, path resolution, the four modern tools (`exec_command`, `write_stdin`, `apply_patch`, `view_image`), write review, and trace metadata. |
| Backup domain | [`backup_module.dart`](../../lib/data/backup/backup_module.dart) | Archive format, snapshot mapping, automatic backup, local and remote transport. [`BackupHost`](../../lib/data/backup/backup_host.dart) is the only Store-facing port. |
| AI upstream | [`ConversationModel`](../../lib/data/ai/conversation_model.dart), [`ConversationCompaction`](../../lib/data/ai/conversation_compaction.dart) | Model selection, the three Pi-aligned wire protocols, fallback, request diagnostics, and context-window compaction. |

## Dependency Rules

- Layer 2 engines (`ai`, `workspace`, `conversation`) never import UI, `Store`,
  feature domains, or backups. Layer 3 feature domains never import UI or
  `Store`; `agent/` and `human/` are mutually forbidden.
- Only `lib/data/store.dart` may own `part` files. The Store is deliberately
  part-free and composes modules with explicit constructor injection.
- A reply engine consumes `ConversationModel`, not a provider, route plan,
  credential pool, or wire adapter. Use a fake model for turn-level tests.
- Tools cross mode boundaries as `HTool` values. The shared executor applies
  permission and approval before invoking a tool. Workspace execution checks
  the binding and tool availability again and keeps diff metadata out of model
  results.
- The tool surface is "resident body + pluggable packs": `send_card`, `ask`,
  optional `fetch_url`/`get_time` fallbacks and `read_skill` are resident;
  the workspace four-pack, the progressive `mcp` wrapper and generation tools
  are mounted only when their session or config is ready. When a workspace is
  bound, the Agent surface drops `get_time` and `fetch_url`, and workspace
  tools replace the need for a separate `send_file` path.
- Companion tools are `memory`, `schedule` and `chat_action`, mounted only in
  companion mode and trimmed by their own switches (for example `schedule`
  disappears when proactive messages are off). Retired per-action tools never
  return to the table.
- `lib/data/human/human_prompt.dart` owns the static rule block. The live
  clock, mood, memory recall, schedule queue and sticker catalogue are appended
  to the latest user turn, never rewritten into the system prompt, so the
  provider can reuse the same cached prefix for consecutive turns.
- `backup/` receives an export callback and read-reliability status through
  `BackupHost`; it never reaches into Store state. A partial load cannot replace
  an automatic backup; a deliberate manual export remains available.

## Machine Gates

`test/architecture_boundary_test.dart` scans source `import` / `export` /
`part` statements and enforces six rules:

1. `lib/data/ai/**` does not reach UI, Store, workspace, human, agent, or backup.
2. `lib/data/workspace/**` does not reach UI, Store, human, agent, or backup.
3. `lib/data/conversation/**` does not reach UI, Store, human, or agent.
4. `lib/data/agent/**` and `lib/data/human/**` never import each other.
5. Only `store.dart` may be a `part` owner, and Store itself must not use `part`.
6. The retired `workspace/host_file_tools.dart` stays deleted while
   `workspace_errors.dart` and `file_preview_sniff.dart` remain present.

`test/architecture_budget_test.dart` adds the size and placement ratchet:

| File | Budget |
| --- | --- |
| `lib/data/store.dart` | <= 700 lines (currently 627) |
| `lib/data/human/companion_conversation.dart` | <= 500 lines (currently 91) |
| `lib/data/human/companion_engine.dart` | <= 1200 lines (currently 1188) |
| every `lib/data/human/tools/*.dart` | <= 250 lines |
| `lib/data/backup*` at the data root | forbidden |
| retired `send_image`, `send_video`, `adjust_rating`, `list_scheduled`, `pin_message`, `edit_message`, `send_typo` | forbidden in `human/tools/` |
| `card_tool.dart`, `mcp_tool.dart`, `schema_compactor.dart` | only in `lib/data/conversation/` |

`test/architecture_boundary_test.dart` additionally keeps the shared tool
files in the conversation layer and checks they have no edge into `human`,
`ui` or `store.dart`.

## Verification

- Companion and shared replies: `companion_conversation_test.dart`,
  `plain_reply_module_test.dart`, `segmented_test.dart`, `sse_stop_test.dart`,
  `tool_surface_test.dart`.
- Agent and tool permissions: `agent_mode_module_test.dart`, `agent_test.dart`,
  `ask_test.dart`, `tool_schema_test.dart`, `progressive_mcp_tool_test.dart`,
  `card_tool_test.dart`, `schema_compactor_test.dart`.
- Prompt cache and tool switches: `companion_conversation_test.dart`,
  `cot_history_test.dart`, `tool_surface_test.dart`.
- Settings layout: `settings_layout_test.dart`, `tools_count_test.dart`,
  `workspace_ui_test.dart`.
- Workspace and backups: `conversation_workspace_test.dart`,
  `workspace_shell_test.dart`, `backup_store_test.dart`, `auto_backup_test.dart`.
- Upstream: `conversation_model_test.dart`, `conversation_compaction_test.dart`,
  `ai_chain_failover_test.dart`.
- Architecture: `architecture_boundary_test.dart`,
  `architecture_budget_test.dart`.
