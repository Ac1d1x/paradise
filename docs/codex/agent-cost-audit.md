# Agent System Cost Audit

This document records what the agent surface actually costs per request, which
parts of it are over-built, and which parts are historical leftovers. It exists
because a one-hour conversation with no tools and low reasoning was costing
roughly one yuan, which is too much for the volume of text exchanged.

Every number below was measured with the project's own `estimateTokens()`, not
guessed. The measurement harness was a throwaway test that drove the real
`StoreChatHost.capabilitiesFor` / `CapabilityComposer.assemble` path; it was
deleted after the run so `flutter test` stays clean.

## 1. Where the tokens go

Fixed per-request overhead, measured on a fresh install:

| State | tools | system | live context | total |
| --- | --- | --- | --- | --- |
| everything off | 0 | 418 | 96 | 515 |
| human engine on, tool sub-switch off | 3 | 534 | 96 | 1 294 |
| **factory default** | **6** | **911** | **125** | **2 691** |

The factory default is the third row: `HumanSettings.enabled` and
`toolsEnabled` both default to true, `baseToolsEnabled` defaults to true, and
`Store.load()` always loads a `HumanHub`.

Per-tool wire size:

| Tool | JSON chars | tokens |
| --- | --- | --- |
| `chat_action` | 1 346 | 374 |
| `memory` | 1 193 | 332 |
| `schedule` | 1 031 | 287 |
| `send_card` | 1 010 | 281 |
| `ask` | 628 | 175 |
| `fetch_url` | 427 | 119 |
| tool prose (`humanToolsStaticPrompt`) | 1 347 | 376 |

So 2 031 of the 2 691 default tokens are the tool surface alone, and three of
those tools (`chat_action`, `memory`, `schedule`, 993 tokens) exist for
companion feel rather than for answering.

### 1.1 The workspace surface is not in that number

The factory default above does **not** include the four workspace tools.
`workspaceEnabled` reads `workspace.toolsEnabled`, which is off until a chat is
bound to a workspace, so a fresh install never puts `exec_command`,
`write_stdin`, `apply_patch` or `view_image` on the wire. Measured separately:

| Tool | JSON chars | tokens |
| --- | --- | --- |
| `exec_command` | 773 | 215 |
| `write_stdin` | 673 | 187 |
| `apply_patch` | 367 | 102 |
| `view_image` | 340 | 95 |
| `<workspace>` prompt fragment | 417 | 116 |

That is **599 tokens of tools plus 116 of prose**, and it only appears in a
conversation the user explicitly bound to a workspace.

This surface was 8 tools (1 104 tokens) before `81c5433` replaced
`read_file` / `write_file` / `edit_file` / `list_dir` / `glob` / `grep` /
`shell` / `view_image` with the four above. The replacement cut the schema cost
by **505 tokens (46%)** while adding the things the old set could not do at all:
interactive sessions (`write_stdin`), atomic multi-file patches with one
combined review diff (`apply_patch`), and real vision input instead of a
preview link. Fewer tools, more capability — the reduction was earned by
deleting overlap, not by dropping features.

The lesson for the rest of this document is the one the companion surface
violates: the workspace pack stayed cheap because each tool is one verb with a
small schema, and because it is only mounted where it is used.

That block is cacheable: `prompt_cache_stability_test.dart` holds the tool bytes
and the system prefix byte-identical between turns, and `tool_wire.dart` puts
`cache_control` on the system block and the last tool. It is a one-time cost,
not the reason a long conversation gets expensive.

The three costs that are *not* cacheable and *do* grow:

1. `agentMaxPass = 8` plus one wrap-up pass means a single reply can make nine
   model calls, each resending the whole context.
2. `kMicroCompactToolChars = 48 000` means tool results are not folded until the
   in-flight turns hold 48 000 characters, about 13 300 tokens. One `fetch_url`
   or command result can hold the context there, and every later pass resends
   it.
3. Compaction never fires on real models. `triggerRatio = 0.75` against a
   context window of 1 000 000 (claude-sonnet-4-5, claude-opus-4-8) needs
   750 000 tokens; `truncateHistory` backstops at 90%. An hour of chat is
   roughly 20 000 to 40 000 tokens, so neither threshold is reachable and the
   transcript grows without bound. Total cost is O(n^2).

Two defaults multiply that:

4. `historyImages = 3`. `imageTokens(3024, 4032)` is 4 165 tokens, so three
   modern phone photos are 12 495 tokens resent on every request, 4.6 times the
   entire fixed prefix.
5. `_inlineFilesTotalChars = 120 000` characters of file bodies, about 33 000
   tokens, also resent every request.

## 2. Over-built, safe to delete

Everything in this section has been deleted. The entries are kept as a record
of what the audit found and why each deletion was safe, not as a to-do list.

### 2.1 Four loop events are emitted and never consumed

`loop_events.dart` declares eleven event classes. `reply_pipeline.dart` handles
five. `LoopTextDelta`, `LoopReasoningDelta`, `LoopToolEnd` and `LoopCompacted`
have no consumer anywhere in `lib/` or `test/`.

`LoopToolEnd` fires once per tool call and carries a full `ToolResultPart`,
which can be tens of thousands of characters. `LoopTextDelta` fires once per
stream delta. Both are pure allocation. Worse, they are a dishonest extension
point: `reply_pipeline` ends its switch with `default: break`, so a future
consumer would believe it is receiving a complete event stream when it is not.

### 2.2 Three `ToolLoopResult` counters nothing reads

`microCompactedCount` has no reader at all, not even a test. `steeringCount` and
`wrappedUp` are read only by `tool_loop_upgrade_test.dart`. The first is pure
bookkeeping and should go; the other two are behavioural contracts and stay.

### 2.3 Two dead getters and one dead getter on the assembler

`CapabilitySwitches.allOff`, `CapabilitySwitches.anyToolSurface` and
`AssembledCapabilities.isEmpty` have zero callers.

### 2.4 `mergeCompactedHistory` is a two-line function with a name

```dart
List<ChatTurn> mergeCompactedHistory(List<ChatTurn> rebuilt, List<ChatTurn> inFlight) =>
    [...rebuilt, ...inFlight];
```

It has one call site. Its comment — keeping the in-flight tail is what stops
compaction from erasing the tool result the model just produced — is worth
keeping, but that belongs at the call site, not behind a named function.

### 2.5 `hasEditableWorld` and `_hasEditableWorld` were two sources of truth

The public one in `human_tools_prompt.dart` decided whether the prompt prose
mentioned `update_world`; the private one in `companion_memory_tools.dart`
decided whether the `memory` tool's action enum contained it. A mismatch meant
the prose advertised an action the schema rejected, and the model then spent a
whole pass on a retry — a full context resend for nothing. Both now read
`CompanionToolContext.editableWorld`.

### 2.6 Two capability-assembly paths that no test compares

`StoreChatHost.capabilitiesFor` takes twelve named arguments and does not pass
`humanTools`. `CompanionEngine._capabilities` takes fifteen and does. Both feed
`CapabilityComposer.assemble`, which takes fifteen named arguments, then
`CapabilityAssembler.assemble`, which takes a thirteen-field `CapabilityInputs`.
Three layers forward the same data.

`prompt_cache_stability_test.dart` only exercises the innermost layer, so the
difference between the two real callers is untested. Today a mismatch is masked
by `_present()` null checks rather than by the type system.

This is worth collapsing, but it is not urgent and it is not free.

## 3. Historical leftovers

### 3.1 `human_pacing.inFence` is dead and duplicated

`human_pacing.dart` exports `inFence` with zero callers. `human_reply_sink.dart`
has a private `_inFence` with an identical body, and that one is live.

### 3.2 `humanAgo` and `ago` are byte-identical

`human_pacing.dart`'s `humanAgo(int ms)` and `companion_tool_context.dart`'s
`ago(int ms)` differ only in name. Both reach the model: `humanAgo` formats the
live context's recency line, `ago` formats the `schedule` tool's reply. Two
copies of a human-readable duration format that the model reads in two places
is a drift waiting to happen.

### 3.3 `hasEditableWorld` and `_hasEditableWorld` are two sources of truth

`human_tools_prompt.dart` has a public `hasEditableWorld`, and
`companion_memory_tools.dart` has a private `_hasEditableWorld` with the same
body. They feed different things: the first decides whether the prompt prose
mentions `update_world`, the second decides whether the `memory` tool's action
enum contains `update_world`.

When they disagree the prompt advertises an action the schema does not accept,
the model calls it, the tool rejects it, and a whole pass is spent on the
retry — a full context resend for nothing. This one is more expensive than the
other leftovers because it burns rounds, not just bytes.

### 3.4 `Store.thinkingFor` and `Store.agentFor` forward to nothing

Both exist only as one-line forwards to `StoreSettings`. Neither has a
production caller; only `agent_test.dart` reads them. `StoreSettings.thinkingFor`
keeps its own doc comment saying new code should call `showThinkingFor`, so the
forward is an API surface with no user.

### 3.5 `agentMode` is a switch production no longer reads

`StoreSettings.agentMode` is written by `setAgentMode`, restored from backups,
and migrated into `showToolCalls` / `showProcessDetails`. No production code
reads it to decide behaviour; `baseToolsEnabled` replaced it. It cannot be
deleted, because old backups and old persona blobs still carry it, but its doc
comment should say so plainly.

## 4. Real cost drivers, pending a decision

These are not over-design. They are defaults that were chosen for a model
window much smaller than the ones in use today. Changing them changes how the
app feels, so they are listed rather than applied.

| Setting | Now | Suggested | Effect |
| --- | --- | --- | --- |
| `agentMaxPass` | 8 | 3 | worst-case reply drops from 9 calls to 4 |
| `kMicroCompactToolChars` | 48 000 | 16 000 | tool-session context peak drops about 2/3 |
| `historyImages` | 3 | 1 | about 8 300 tokens saved per request with photos |
| `_inlineFilesTotalChars` | 120 000 | 40 000 | up to 22 000 tokens saved per request with attachments |
| compaction trigger | `window * 0.75` | `min(window * 0.75, 40 000)` | the only change that bounds O(n^2) |
| `memory.forContext` | 12 items / 2 400 chars | 8 / 1 600 | about 200 tokens per request, non-cacheable |

The compaction cap matters most. Without it every other number is a constant
factor on a cost that still grows with the square of the conversation length.

## 5. Deliberately kept

- The byte-stable prompt design. The two-file split between
  `human_engine_prompt.dart` (engine contract, never imports tools) and
  `human_tools_prompt.dart` (tool prose, appended only when the tool switch is
  on), the id-sorted sticker catalogue and the name-sorted tool table all exist
  to keep the cache prefix intact. This is the most valuable thing in the
  subsystem, not over-design.
- The 63-token `baseToolPrompt`. It states that tool output is data and not
  instructions. Removing it saves almost nothing and drops a prompt-injection
  guard.
- `send_card` at 281 tokens. The instruction telling the model to draw with
  `send_card` instead of TikZ depends on it; the tool and the instruction are
  one unit.
- The `agentMode` field itself, for backup round-trips (see 3.5).
- `tikz_guard.dart`, `tool_permission.dart` and `message_files.dart`. They are
  small, but they were extracted on purpose and folding them back would only
  grow a `chat_controller.dart` that is already 1 363 lines.
- `ask` and `fetch_url`. Together 294 tokens, the cheapest two tools in the
  set, and each is the only channel for its job.
