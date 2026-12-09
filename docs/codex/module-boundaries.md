# Runtime Module Ownership

These are four maintenance areas inside the existing Flutter package, not four
deployments. `Store` is the composition point and UI facade. Modules must not
import it or use `part of 'store.dart'` to read its state.

| Area | Entry point | Owns |
| --- | --- | --- |
| Companion chat | [`CompanionConversation`](../../lib/data/human/companion_conversation.dart) | Persona context, humanized replies and pacing, memory, reminders, and proactive turns. [`generationTools`](../../lib/data/human/generation_tools.dart) supplies the chat's image and voice cards. |
| Personal assistant Agent | [`AgentMode`](../../lib/data/agent/agent_mode.dart) | Agent prompt rules and the built-in tool catalog. Workspace, MCP, and skill tools arrive through explicit inputs; the module has no workspace runtime or provider client of its own. |
| External infrastructure | [`ConversationWorkspace`](../../lib/data/workspace/conversation_workspace.dart), [`BackupService`](../../lib/data/infrastructure/backup_service.dart) | Workspace availability, path resolution, tool execution, write review, and trace metadata; backup cadence, local snapshots, and remote transport. SQLite and file storage remain in `db.dart` and the file helpers. |
| AI upstream | [`ConversationModel`](../../lib/data/ai/conversation_model.dart), [`ConversationCompaction`](../../lib/data/ai/conversation_compaction.dart) | Model selection, streaming passes, fallback, request diagnostics, and context window compaction. The production model port delegates to the existing `AiGateway`. |

## Dependency Rules

- A reply engine consumes `ConversationModel`, not a provider, route plan,
  credential pool, or wire adapter. Use a fake model for turn-level tests.
- Tools cross mode boundaries as `HTool` values. The shared executor applies
  permission and approval before invoking a tool. Workspace execution checks
  the binding and tool availability again and keeps diff metadata out of model
  results. Do not bypass either of these boundaries in a new mode.
- `data/conversation/` owns shared run state, history and attachment assembly,
  and the non-humanized reply loop. `Store` selects the reply path, supplies
  application dependencies, publishes trace and transcript updates, and flushes
  state. Humanization and Agent remain independent switches: when both are on,
  Companion runs the turn and Agent-style trace rows are enabled.
- `backup_store.dart` is the remaining Store-specific snapshot and restore
  mapping. The backup service receives an export callback and read-reliability
  status instead of accessing chat state. A partial load cannot replace an
  automatic backup; a deliberate manual export remains available.

## Verification

- Companion and shared replies: `companion_conversation_test.dart`,
  `plain_reply_module_test.dart`, `segmented_test.dart`, `sse_stop_test.dart`.
- Agent and tool permissions: `agent_mode_module_test.dart`, `agent_test.dart`,
  `ask_test.dart`.
- Workspace and backups: `conversation_workspace_test.dart`,
  `workspace_shell_test.dart`, `backup_store_test.dart`, `auto_backup_test.dart`.
- Upstream: `conversation_model_test.dart`, `conversation_compaction_test.dart`,
  `ai_chain_failover_test.dart`.
