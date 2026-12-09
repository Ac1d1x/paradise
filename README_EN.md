<div align="center">

# Paradise

An immersive AI chat app in the style of Telegram.

[![CI](https://github.com/Celvra/paradise/actions/workflows/ci.yml/badge.svg)](https://github.com/Celvra/paradise/actions/workflows/ci.yml)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL%20v3-blue.svg)](LICENSE)
[![Platform: Android](https://img.shields.io/badge/Platform-Android-3DDC84.svg)](https://developer.android.com)

[中文](README.md)

</div>

---

## Development status

We have essentially finished the main requirements of this project and it has been tested on Android. Since I have no other devices to test on, community support is needed.

## What it includes

- SillyTavern-like persona cards, for both the AI and yourself.
- Immersive conversation. You talk to the AI the way you would talk to a person.
- An affection system. You have to build up to a new character over time.
- Persistent memory. The built-in memory system lets the AI create and edit long-term memories.
- Workspace. Give the AI a directory of its own with a bundled Alpine Linux terminal for commands, file search and image inspection, plus multi-file patches; you see the full change before it lands.
- A fallback chain that can try a backup model if a request fails before a reply starts.
- Agent mode, which shows the AI's tool calls and its reasoning.
- Export persona cards and memories. Session export and similar are planned.
- Supports OpenAI Chat Completions (including compatible services), OpenAI Responses and Anthropic Messages. Multimodal input is supported; output is not, and will not be.
- Model metadata is fetched from models.dev.

There is more. Leave yourself something to find.

### Immersive conversation

For a better sense of immersion, this project offers:

- A typo system. The AI will now and then misspell something on purpose, then recall the message to correct itself.
- A sticker system. The AI sends the right sticker at the right moment, and it also collects the ones you send into its library. You can of course manage it by hand too.
- Proactive messages. The AI calls the proactive message tool and sets a time for its next message, so it can check on you and break the ice on its own.
- Message splitting. The AI sends several messages in a row, like a person, to imitate the pauses in typing.
- Read time and pacing. The AI reads your message for a moment before answering and pauses between its bubbles, and the overall pace is yours to set.
- A follow-up dice. After a reply the AI may decide on its own to pick the thread back up, minutes to a couple of hours later.
- Quick adjustment. You can adjust the AI's output style quickly. Short, standard or casual.
- Presence status. The AI can change its own presence, to show read-but-not-replied, away, or do not disturb.
- Ratings. During a conversation the AI picks up your attitude towards the current turn and adjusts its style and its sending frequency on its own.

## AI Setup

1. Open **Settings → AI → Providers → Add Provider**. Choose a preset or enter a custom address, then enter your API key. The wizard checks reachability, fetches the model list and tries a test reply. You can save even if a check fails.
2. In **Chain → Add Model**, put your primary model first, followed by backups. If the list is unavailable, you can enter the model ID by hand on the provider details page.

- **Fallback chain:** Skips missing or disabled providers and those without a usable key. Once output starts, a failure leaves the partial reply in place rather than switching models mid-reply.
- **Timeouts and cooldown:** The **Advanced** defaults are 20 s to response headers, 45 s to the first stream event and 60 s idle between events, with no total limit. Reasoning events count as activity. Cooldown temporarily moves repeatedly failing nodes to the end; it can be cleared or turned off.
- **Multiple keys:** Keep multiple labelled keys per provider. Chat can try another enabled key on authentication, quota or rate-limit errors before moving to the next node.
- **Request logs:** In **Advanced**, you can toggle logging, copy or clear up to 100 recent redacted entries kept in memory. Review copied logs before sharing.

### Keys and backups

Use the dedicated API key field rather than putting keys in URLs, custom headers or request bodies. Keys are stored on the device without app-level encryption.

Legacy JSON backups, older ZIPs containing `backup.json`, and full local snapshots can contain plaintext keys. v2 archives (including WebDAV/S3 uploads) omit the saved provider keys and remote backup credentials; re-enter them after restoring on a fresh install. v2 can still include custom headers and chat data, so treat the archives as private.

## Contributing

Please see [CONTRIBUTING.md](CONTRIBUTING.md).

## Acknowledgements

- [Kelivo](https://github.com/Chevey339/kelivo) — reference for ToolCall and MCP, the PRoot container and the sandbox
- [SillyTavern](https://github.com/SillyTavern/SillyTavern) — reference for persona cards
- [Telegram Android](https://github.com/DrKLO/Telegram) — reference for the UI and UX, ported to Flutter

### Translation

- 殘月 (English, 简体中文, 繁體中文)

## Licence

GNU Affero General Public License v3.0, that is, AGPL v3.

Developer: 殘月. You may not redistribute or commercialise it without publishing the source. Full terms in [LICENSE](LICENSE).

## Community

These are the only official channels we provide, so anywhere else is unofficial. Please check carefully before you trust it.

QQ group: 272298906
https://qm.qq.com/q/BeQPYWuzVS

Discord
https://discord.gg/aQaNUHPsw
