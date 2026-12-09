# Codex 施工提示词：AI 服务接入收敛 + 容灾链路重设计

> 把本文件整体交给 Codex 作为任务说明。仓库根：`d:\codex\BASS`（Flutter，包名 `paradise`）。
> 本文基于对源码与 `.cc-topology` 的静态阅读写成；**当时本机 shell 没有 flutter，未做编译/测试验证**，下面凡标 `[待核]` 的结论请你先自己验证再动手。

---

## 0. 执行规则（先读）

1. **先 `git status` / `git log -3` / `git diff --stat`，再动手。** 工作区有约 38 个未提交改动（上一轮 "Phase 3A…" 之后的在途施工：`gateway.dart`、`router.dart`、`health.dart`、`lib/ui/ai/*`、`endpoint_probe.dart` 等）。这些是用户的在途成果：**禁止** `git reset/checkout/stash/clean` 或任何会丢弃它们的操作。动手前确认没有另一个会话在改同一棵树。
2. **拓扑已过期，不要完全信 `.cc-topology`**：`services-ai-client` 仍锚定已删除的 `lib/data/ai_client.dart`；`gateway/router/health/request_log/endpoint_probe/model_params` 与 `lib/ui/ai/*` 都没有登记。以源码为准，最后一步修拓扑（见 §6）。
3. **分步施工、每步一个 commit**（仓库惯例：一阶段一提交，message 英文祈使句）。每步结束必须 `flutter analyze --no-pub --no-fatal-infos`（errors/warnings 清零）和 `flutter test --no-pub` 全绿。CI 固定 Flutter 3.47.5 stable。找不到 flutter 就明确报告“未能运行”，**不得声称通过**。
4. 动 `lib/l10n/arb/*.arb` 必须 `app_en`（模板）/`app_zh`/`app_zh_Hant` 三份 key 一致，并运行 `flutter gen-l10n`，生成物 `lib/l10n/gen/` 一并提交。用户可见文案不要硬编码。
5. 设置/备份向后兼容是硬约束：旧版 `ai.settings`（schema 2）、旧备份、旧 `speech.*` prefs 必须无损升级；任何迁移都要有测试。
6. 不得在日志、异常、请求记录里泄露 key；沿用 `redactSecrets`。
7. 保持现有代码风格（短注释、解释 *为什么*）；不要顺手重构无关模块（store 的聊天逻辑、UI 皮肤、人性化层不在范围内）。
8. 跨文件行尾：仓库内 CRLF/LF 混用，**编辑时保持各文件原行尾**，避免整文件 diff。

---

## 1. 现状基线（已核实的事实）

### 1.1 协议与接入面

| 能力 | 现状 | 位置 |
|---|---|---|
| 聊天 | 4 种 `ProviderKind`：`openaiChat` / `openaiResponses` / `gemini` / `anthropic`，用户手选；向导里 `guessProtocol` 只看 host（anthropic.com / googleapis / 以 `/responses` 结尾） | `lib/data/ai/provider_types.dart`、`adapters.dart`、`endpoint_probe.dart`、`lib/ui/ai/provider_wizard.dart`、`lib/ui/provider_detail_page.dart` |
| 模型列表 | `GET {base}{modelsPath}`，只取 `data/models/result/items` 数组，**无分页** | `fetcher.dart` `fetchProviderModels` |
| 生图 | OpenAI `/images/generations`，认 `b64_json`/`url`；选一个 provider+model，**只取第一个可用 key，无轮换/冷却/回退** | `lib/data/ai/image_gen.dart`、`lib/data/store_gen.dart:62` |
| 语音 | OpenAI `/audio/speech`；独立单例 `SpeechConfig`（自带 baseUrl/key/authStyle，用 `Provider.defaults(kind: openaiChat)` 伪装成 provider）；无健康记录、无回退 | `lib/data/ai/speech.dart`、`lib/data/speech_config.dart`、`lib/core/speech.dart` `TtsEndpoint`、`gen_prefs.dart` |
| 其它 | 一次性探测/编辑器补全（`gateway.probe/complete/planForEditor`）、摘要压缩（`summaryNode`）、models.dev 目录（只补元数据，不属于接入） | `gateway.dart`、`ai_config.dart`、`registry.dart` |

### 1.2 容灾现状（Phase 3A 之后的设计意图，已在 `router/health/gateway` 落地）

- `HealthBook`：key 作用域（auth 30min / quota 15min→2h 升级 / rate 用 retry-after 或 20s→5m）、target(provider,model) 作用域（server/network/timeout/empty，连续 2 次后 20s→5m）、half-open 探测 `tryStartAttempt`、`nextKeyStart` 轮询。
- `Router.plan`：按 chain 顺序产出 `ready` 在前、`cooling` target 在后；**key 全在冷却的 node 直接 skip（`SkipReason.cooling`）**。
- `AiGateway.run/complete/probe/listModels/trackRequest`。
- 多 key 池 `KeyEntry`、`NetPolicy`（connect 20s / firstEvent 45s / idle 60s / total 0）、`ModelParams`、`RequestLog`。

### 1.3 ⚠ 当前树大概率不能编译 `[待核]`

`lib/data/ai/chain.dart` 与 `test/ai_chain_test.dart` 在 `git status` 中**未修改**，仍是旧契约：
`runChain({settings, apiKeys: Map<String,String>, nodes, ...})`、`StreamRequest(apiKey: …)`、`ChainEventKind{node, degraded, failed}`；
而新代码已经是：`gateway.dart` 调 `runChain(targets:, health:, log:, kind:, …)` 并发出 `ChainEvent(ChainEventKind.skipped, node:, skipReason:, coolingLeft:, message:)`；`adapter.dart` 的 `StreamRequest` 是 `key: ResolvedKey, params, net`；`store.dart`/`store_human.dart` 用 `ChainOptions(sessionId, onCompact, onEvent)`。
→ **chain.dart 重写是第一个必须完成的任务（Step 0）。**

### 1.4 已发现的缺陷/债务（顺手要解决的）

1. 协议要用户手选；用户只会粘贴地址+key。
2. `https://host`（缺 `/v1`）只会得到 404 + “可能缺 /v1” 的文字提示；`https://api.deepseek.com/anthropic` 这类 Anthropic 兼容地址会被当成 OpenAI Chat。
3. Anthropic `/v1/models` 默认 `limit=20` `[待核官方文档]`，现在只拉一页 → 模型列表被截断。
4. **同一 endpoint 的多个 node 各自超时**：endpoint 挂了，链上每个 node 都要等 connect 20s ×（retries+1）才轮到下一家；最坏单 node >2 分钟。冷却只到 (provider,model) 粒度，没有 endpoint 粒度。
5. 所有 key 冷却 ⇒ node 被 skip ⇒ 若全链如此，用户点发送直接报错而**一次真实请求都没发**；冷却应是“降级优先级”，不是“封禁”。
6. 对 `badRequest` 里的“参数不支持”（`temperature`/`top_p`/`reasoning_effort` 被网关拒）没有自适应，用户只能手动去 node 参数里关。
7. 网关不支持流式（直接回 JSON）时，SSE 解析器得到空流 → `empty` → 误判为节点故障。
8. 生图/语音无容灾；`SpeechConfig` 的 key 不在 `AiConfig.allSecrets`，其它位置的脱敏覆盖不到。
9. Gemini 原生协议带来 `AuthStyle.queryKey/googHeader`、`geminiContents/geminiTools/feedGemini`、`_GeminiAdapter`、`defaultChatPath(gemini)='/models'` 等专用分支。

---

## 2. 目标与第一性原则

**目标**：对外只剩三种线上协议 —— **OpenAI Chat Completions（旧）、OpenAI Responses（新）、Anthropic Messages（Claude）** —— 外加生图 `/images/generations`、语音 `/audio/speech` 两个 OpenAI 标准旁路。用户填地址（+key）后，App **自动**判定协议、补全路径与鉴权方式；容灾链路重新设计，默认零配置可靠，同时所有旋钮保留在“高级”里。

**第一性原则**（遇到取舍时按此裁决）：

1. **用户的意图只有两句话**：“这个地址+key 能用”“坏了就换下一个”。其余（协议、路径、鉴权头、重试、冷却）都是 App 的责任。
2. **默认路径零决策；复杂度渐进披露**：L0 = 地址 + key（+ 选模型）；L1 = 多 key、排序、启停；L2 = 协议/路径/鉴权/头/体/超时/参数覆盖。L2 的**每个现有字段都保留**，只是不再出现在 L0。
3. **失败有归属域**：key / endpoint / target(模型) / request。惩罚只落在真正出错的域，其它域不受牵连。
4. **快速失败优于耐心等待**：对“重试大概率没用”的错误（连不上、超时、路由不存在）立刻换下一家；对“重试有用”的（429 带 retry-after、偶发 5xx、空回复）才在原地重试。
5. **用户主动发起的请求永不空手而归**：只要存在任何已配置的 key，就至少发出一次真实请求。
6. **安静成功，可行动地失败**：成功不打扰（发生回退时只给一行轻提示）；彻底失败时给**一句可执行的建议**（哪个 endpoint、哪个原因、去哪改），而不是原始错误堆砌。
7. **探测要便宜且确定**：自动识别最多 2 次 GET + 3 次极小 POST，顺序固定，可取消，可单测。

---

## 3. 目标设计

### 3.1 协议集合与数据模型

- `ProviderKind { openaiChat, openaiResponses, anthropic }`。**移除 `gemini`**：Gemini 用户走其 OpenAI 兼容端点 `https://generativelanguage.googleapis.com/v1beta/openai`（Bearer 鉴权，Chat Completions）。
- 线上枚举串保持 `'openai-chat' | 'openai-responses' | 'anthropic'`。`providerKindOf('gemini')` **不能**静默落回 openaiChat 就算完——必须在 `Provider.fromJson`/`sanitizeAiSettings` 做**整条 provider 迁移**：
  - host 是 `generativelanguage.googleapis.com` 且 path 以 `/v1beta` 结尾 → `baseUrl = …/v1beta/openai`，`kind = openaiChat`，`chatPath = '/chat/completions'`，`modelsPath = '/models'`，`authStyle = bearer`；
  - 其它 gemini 自定义地址 → 仅改 `kind = openaiChat`、`chatPath` 置为默认、`authStyle` 若是 googHeader/queryKey 改 bearer，并保留用户的 extraHeaders/extraBody。
- 新增 `Provider.kindAuto: bool`（true = 协议由自动识别得出；用户在高级里手动指定后置 false，之后**不再自动改写**）。序列化键 `kindAuto`，缺省按 true。
- `AuthStyle` 枚举**保留全部取值**（旧数据兼容），但：默认值由协议派生（`openai* → bearer`，`anthropic → xApiKey`）；选择器只展示 `bearer` / `x-api-key`，若当前值是 `queryKey`/`googHeader` 则额外展示该项直到用户改掉。`anthropic-version` 头沿用（见 `authHeaders`）。
- `AiSettings.schemaVersion` 2 → 3；`sanitizeAiSettings` 与备份导入（`backup_store.dart`）走同一迁移函数；旧 schema 读入后写回一次。
- Gemini 专用代码删除：`_GeminiAdapter`、`_geminiUrl/_geminiThinking*`、`tool_wire.dart` 的 `geminiContents/geminiTools`、`ToolAccumulator.feedGemini`、`defaultChatPath(gemini)`、`key_pool_page.dart` 的 gemini 分支、向导/详情页协议选择器里的 gemini 项。内置 seed `gemini` provider 改为上述兼容端点（`id` 不变，避免 chain 引用断裂）。
- 对话/思考/工具调用的协议内行为（`ThinkSplitter`、`ToolAccumulator`、Responses/Anthropic 的推理参数策略）**不改**，除非 §3.4/§3.5 明确要求。

### 3.2 地址 → 协议 自动识别

分两层，均放在 `lib/data/ai/endpoint_probe.dart`（或拆出 `endpoint_detect.dart`，二者导出保持兼容；现有 `normalizeBaseUrl`/`guessProtocol` 及其测试 `test/ai_endpoint_probe_test.dart` 继续有效，可扩展不可破坏）。

**A. 纯函数 `guessEndpoint(String raw, {String key = ''}) → EndpointGuess`（无网络，必须单测）**

- 补 scheme、去尾斜杠；识别并剥离**完整端点后缀**，同时把它变成协议线索：
  `…/chat/completions → openaiChat`、`…/responses → openaiResponses`、`…/messages → anthropic`；仅剥离不产生线索：`…/models`、`…/images/generations`、`…/audio/speech`。
- 线索来源与优先级：**URL 端点后缀 > host 规则 > path 含 `anthropic` 段（如 `…/anthropic`，DeepSeek/智谱/Moonshot 的 Claude 兼容入口）> key 前缀（`sk-ant-` → anthropic；`AIza` → 提示改用 Gemini 兼容地址）> 默认 openaiChat**。host 规则：`*.anthropic.com → anthropic`；`api.openai.com → openaiResponses`（与现有 seed 一致）；`generativelanguage.googleapis.com` 且无 `/openai` → **自动改写**为 `/v1beta/openai` + openaiChat。
- 输出：`baseCandidates`（如给定路径末段不是 `v\d+`：`[as-given, as-given + '/v1']`；否则只有它自己）、`protocolOrder`（线索在前，其余按 `[openaiChat, openaiResponses, anthropic]` 补全，去重）、`stripped`（是否剥离过后缀）。

**B. `detectEndpoint(...)`（网络，≤2 GET + ≤3 POST，顺序固定，可取消，用 `AiCancel`）**

```
入参: guess, key, 可选 userModel, cancel, net(connect 10s / firstEvent 20s)
1. 模型阶段（免费）: 对每个 baseCandidate b
     GET b + modelsPath   —— 鉴权按 protocolOrder.first 派生的默认；若 401/403 且存在另一种鉴权，仅换一次
     2xx 且解析出模型数组 → 定 base=b，同时记“列表形状”(条目含 type=='model' 且有 display_name 或 has_more ⇒ anthropic 形状，作线索)
     404 / HTML → 试下一个 b
     401/403(换过鉴权仍是) → 立即结束，结果 = keyInvalid（协议无关）
     连接失败/超时 → 立即结束，结果 = network（不再试别的前缀）
   都失败 → 无模型列表，进入第 2 步时对每个 b 都要尝试（上限仍是 3 次 POST，见下）
2. 选探测模型: userModel ?? 列表里首个“可聊天”模型（排除 textToImage/embedding/tts 类） ?? null
     null ⇒ 返回 needsModel，由 UI 只在这一步弹出“输入一个模型名”，不要猜
3. 聊天阶段: 按 protocolOrder 依次（最多 3 次）用**真实 adapter** 发极小流式请求
     （'Reply with OK.'，maxOutput ≥ 16，Responses 要求不小于 16；Anthropic 的 messages 路径对 b 与 b+'/v1' 都要考虑，因为 `…/anthropic` + `/v1/messages` 才对）
   判定（按优先级记最好的一个）:
     成功(收到可见块)                 → 采用，结束
     400/422（路由在，请求被拒）       → “路由存在”，记为候选，继续试下一协议
     429/402（限流/欠费 = key 有效）    → 采用该协议并附带 warning
     401/403                           → 换一次鉴权重试；仍失败 → 结束 = keyInvalid
     404/405/HTML/路由不存在            → 下一协议
     5xx/超时/连接失败                  → 记录，继续试下一协议
   排名: 成功 > 429/402 > 400/422 > 其它；全部失败时返回最优候选 + 全部步骤的错误摘要
4. 返回 DetectResult { baseUrl, kind, authStyle, models?, probedModel, warnings, steps[], error? }
   steps 供 UI 显示三行进度：连接 / 协议 / 模型 / 回复
```

约束：探测请求同样走 `RequestLog`（`kind: 'detect'`，脱敏）；**不写入** `HealthBook`（草稿 key 不污染健康状态）；不要用 `trackRequest` 之外的新 HTTP 栈，复用 `postJson/getJson/readSse/authHeaders`。

**落盘与重检**：识别成功 → `kind=…, kindAuto=true`、`baseUrl` 为定下的 base、`chatPath` 设为该协议默认（`defaultChatPath`）、`authStyle` 为实际成功的那一种。provider 详情页加“重新检测”按钮（仅 `kindAuto==true` 或用户主动点）；编辑 baseUrl 后提示重检。**不做运行期静默自愈**（见 §7）。

**旁路地址**：生图/语音页的地址输入只做 `normalizeBaseUrl`（把 `/images/generations`、`/audio/speech` 一并加入后缀剥离）；它们没有协议选择。

### 3.3 能力通道统一到 Endpoint（共享地址 + key + 健康）

用户视角：**同一个 endpoint 配一次**，能做聊天，也可以被选去生图/语音；不再为“让角色说话”造假 provider（`SpeechConfig` 当年分离的理由要保留）。

- **生图**：`AiSettings` 新增 `imageChain: List<ChainNode>`（schema 3 迁移：原 `imageProviderId/imageModelId` → 单节点；保留这两个字段名作为**只读派生 getter**（取首个启用节点），以免波及 `genPrefsFor`、persona 覆盖、`ai_model_picker` 等调用点；`copyWith` 同步）。persona 的 image 覆盖 = **前置一个临时节点**，其后接全局 `imageChain`。
  - 新增 `AiGateway.generateImage(...)`：用 `Router` 对 `imageChain` 出计划（key 池 + 冷却），按 §3.4 的同一套错误策略逐 target、逐 key 尝试，记录 `HealthBook` 与 `RequestLog(kind:'image')`，返回 `(GeneratedImage, servedNode)`。`store_gen.dart` 改为调用它（保留 `trackRequest` 的日志语义，不要双记）。
  - 生图是非流式；per-attempt 总时限保持 180s，但 **connect 阶段**遵守 `NetPolicy.connectMs`；`downloadImage` 失败只重试下载 1 次，**不**因下载失败重新生成（费钱）。
  - UI：默认仍是一行“图片模型”；“备用”入口放在高级里（添加第二个节点）。
- **语音**：
  - `SpeechConfig` 增加 `providerId`（空 = 用自己的 baseUrl/key；非空 = 复用 AI 列表里的某 endpoint 的地址与 key 池）。选择器：“使用已有服务 / 自定义地址”。
  - 鉴权方式由默认派生，`speech.authStyle` 选择器移入高级；旧 prefs 无损读取。
  - **回退 = 设备 TTS**：API 引擎一次合成失败（非用户取消）→ **本句**回退到系统语音，不改持久化的引擎设置，同一会话只提示一次；对 `('speech', model)` 记入 `HealthBook`，连续 2 次失败后 60s 内直接走系统语音，不再为每句话白等超时。
  - 语音 key 要进脱敏：`AiConfig` 增加 `Iterable<String> Function()? extraSecrets` 注入点（由 `Store` 把 `SpeechConfig.apiKey` 接进来），`allSecrets` 合并之。
- 模型选择器 `ModelPurpose.image` 已存在，沿用；语音模型/音色仍是自由文本（接口没有标准列表）。

### 3.4 容灾 v2

**失败域与策略表**（以 `AiErrorKind` 为准，`errors.dart` 的分类函数按需补强，但不要破坏现有测试语义）：

| 错误 | 归属域 | 本次请求内动作 | 健康记录 |
|---|---|---|---|
| `auth` 401/403 | key | **立刻换同 endpoint 下一把 key**，无退避；无 key 可换 → 下一个 node | key 冷却 30min（编辑/重启用 key 即 `reset`） |
| `quota` 402/余额 | key | 同上 | key 15min→最高 2h 升级 |
| `rate` 429 | key | 有其它 key → 换 key；仅一把 key 且 `retryAfter ≤ 3s` → 原地等一次；否则 → 下一个 node | key 冷却取 `retryAfter`（**上限 5min**）或 20s→5m |
| `network`/`timeout`（连接阶段，尚无响应） | **endpoint** | **不在原 node 重试**，直接下一个 node；同 endpoint 的其它 node 因 endpoint 冷却被直接跳到末尾 | 新增 endpoint 域：首次失败即冷却 20s→最高 5m |
| `timeout` first-event / idle | target | 不原地重试，下一个 node | target，沿用 2 次后冷却 |
| `server` 5xx/overloaded | target | `node.retries>0` 时原地退避重试（1s,2s,4s），耗尽 → 下一个 node | target，沿用 |
| `empty` | target | 原地重试一次（现有 retryable 语义） | target，沿用 |
| `notFound`（路由 404/405/HTML 网关页） | endpoint 配置 | 不重试，下一个 node | target 冷却 10min；诊断提示“地址/协议可能不对→重新检测” |
| `notFound`（正文指向模型不存在） | target | 不重试，下一个 node | target 冷却 10min |
| `badRequest` 400/422 | request | 见 §3.5 参数自适应；否则不重试、下一个 node | 无 |
| `contextOverflow` | request | 压缩后同 node 重试一次；仍溢出 → 下一个 node | 无 |
| `aborted` | — | 立刻结束 | 无 |

**算法要点（`chain.dart` / `router.dart` / `health.dart`）**

1. **HealthBook 增加 endpoint 域**：`_endpoints: Map<String /*providerId*/, _HealthEntry>`，`endpointCooling(providerId)`、`onFailure` 里为“连接阶段失败”写入；`onSuccess` 清除。`reset(providerId:)` 同步清理。`Router.plan` 把 endpoint 处于冷却的 target 归入 `cooling`（排到末尾，不丢弃）。
2. **key 轮换是第一级重试**：每个 target 内，从 `health.nextKeyStart` 起按轮询顺序，每把 key 每次 run 最多试一次；key 级错误换 key 不计入 `node.retries`、不退避。
3. **退避只用于 `server`/`empty`/带短 `retryAfter` 的 rate**；`network/timeout` 不退避。保持现有 `backoffMs` 注入点（测试用）。
4. **half-open**：冷却到期后经 `tryStartAttempt` 只放行一个探测；`try/finally` 里必须 `HealthAttempt.release()`；成功 `onSuccess(..., ttftMs)`，失败 `onFailure`。
5. **“永不空手”**：`gateway.run` 在 `plan.targets` 为空、但 `plan.skipped` 里存在 `cooling` 项时，选**剩余冷却最短**的那个 target 强制放行一次（`force`），日志标注 `forced`；仅当 `noKey/providerMissing/providerDisabled` 才直接失败。冷却是排序惩罚，不是封禁。
6. **已有可见输出则不换家**：保留现有行为（已出字/工具调用就保留部分结果，不中途切 provider）。
7. **事件**：`ChainEventKind` 至少 `{node, skipped, keyRotated, degraded, failed}`；字段以 `gateway.dart`、`store.dart`、`store_human.dart` 现用法为准（`node/skipReason/coolingLeft/message`）。
8. **失败建议 `FailureAdvice`**：新增纯函数 `adviseFailure(List<AttemptReport>, List<SkippedTarget>) → FailureAdvice{kind, providerName, modelId}`，按“最可修复”优先级选一个主因：`auth > quota > notFound(路由/模型) > network > server > rate > 其它`。`lib/l10n/errors.dart` 增加对应 l10n 文案（一句话 + 去哪改）。`store.dart`/`store_human.dart` 在“整条链失败”时展示它（保留现有 `describeErrorL10n` + 原文作为次要信息）。**成功但发生过回退**时只给一行轻提示（复用现有 `lastServedBy`/degraded 展示通道，不新增弹窗）。
9. **时限**：`NetPolicy` 默认值与持久化格式**不变**；最坏等待的收益来自“不对 network/timeout 原地重试 + endpoint 冷却”。

### 3.5 兼容性垫片（让“不懂配置”的用户也能用上各路网关）

- **参数自适应**：同一 target 收到 400/422 且消息命中“`temperature|top_p|reasoning|reasoning_effort|max_tokens|max_completion_tokens|stream_options` + `unsupported|not supported|unknown|unrecognized|invalid`” → 去掉对应字段**重试一次**，把规则记入内存表 `ParamQuirks[(providerId, modelId)]`（会话级；是否落盘由你判断，落盘需有上限与迁移）。`max_tokens ↔ max_completion_tokens` 互换作为首选修正。
- **非流式回退**：流式请求得到 `Content-Type: application/json`（非 `text/event-stream`）且为 2xx → 按所选协议解析为完整响应，合成 `StreamChunk`（文本、推理、工具调用），而不是判 `empty`。
- 两项都放 `adapters.dart`/`sse.dart` 附近，写成小而独立、可单测的函数。

### 3.6 用户可见面（渐进披露）

- **L0** 添加服务向导（现有 `provider_wizard.dart` 改造）：只有“地址 + Key”（预设选择保持可选）。点“检测”→ 四行进度（连接 / 协议 / 模型 / 回复），协议行显示“OpenAI Chat · 自动识别”。仅当无模型列表时才出现“输入一个模型名”。成功即保存并（沿用现有）询问是否加入对话链。
- **L1** provider 详情：协议徽标（只读，含“自动/手动”）、“重新检测”、多 key、启停、模型列表刷新。聊天链页：顺序即优先级（文案用“备用”表述），启停/复制/重试数保持。
- **L2** 高级折叠：协议覆盖（三选一，设置后 `kindAuto=false`）、鉴权头、各路径（chat/models/images/speech，支持绝对 URL）、extraHeaders/extraBody、UA、sessionHeader、每 node 参数与超时、冷却开关、请求日志、生图备用节点、语音鉴权。**现有全部字段保留，不得删。**
- `route_preview.dart` / `ai_diagnostics_page.dart` 显示 endpoint 冷却状态与 `forced`/`keyRotated` 记录。

---

## 4. 施工步骤（严格按序，每步独立 commit）

### Step 0 —— 恢复可编译基线（不改策略）
- 重写 `chain.dart`，对齐当前契约：`runChain(targets, system, messages, tools, options, settings, health, log, kind)`；用 `ResolvedTarget/ResolvedKey/NetPolicy/ModelParams`；`StreamRequest(key:, params:, net:)`；`ChainEvent` 补 `skipReason/coolingLeft`；`ChainEventKind` 增 `skipped`；按 key 轮询（`nextKeyStart`）、`tryStartAttempt/release/onSuccess/onFailure`、`RequestLog` 记录；**语义对齐旧版**（顺序 node、`retries`、`backoffMs`、`onCompact`、visible 后不换家、取消即停）。
- 更新 `test/ai_chain_test.dart` 到新契约（`adapterOverride` seam 保留）。
- 跑 analyze/test，修到全绿（含已改动但可能未跑过的 `ai_port_*`、`header_wire`、`ai_settings_*`、`backup_store`、`compaction` 等）。
- 该 commit 会包含用户的在途 WIP；commit message 注明“restore chain against gateway/router/health contracts (includes in-progress Phase 3 work)”。

### Step 1 —— 协议收敛到三种
- §3.1 全部：移除 gemini、`kindAuto`、schema 3 迁移（含备份导入路径）、seed gemini 改兼容端点、AuthStyle 选择器收敛。
- Anthropic 模型列表：追加 `limit=1000` 并按 `has_more/last_id → after_id` 翻页（≤5 页）`[待核官方文档]`；OpenAI 系保持现状。
- 测试：把 `ai_port_wire_test.dart` 的 Gemini 用例改为“迁移用例”；新增 `ai_settings_migration_test` 覆盖 gemini（官方与自定义）、schema 2→3、`kindAuto` 缺省；备份往返。

### Step 2 —— 地址自动识别
- §3.2：`guessEndpoint`（纯函数，表驱动单测，覆盖：全端点后缀、缺 /v1、`/anthropic` 入口、Gemini 地址改写、key 前缀、大小写/无 scheme/带 query/带端口）。
- `detectEndpoint`：用本地 `HttpServer` 搭多种假网关做测试（参考 `ai_port_wire_test.dart`）：①只支持 Chat；②只支持 Responses；③只支持 Anthropic（`/anthropic/v1/messages`，`x-api-key`）；④缺 /v1 才通；⑤无 `/models`；⑥401；⑦429；⑧400 路由存在；⑨连接拒绝；⑩取消。断言请求次数上限与顺序。
- 向导与 provider 详情页接入；旁路地址后缀剥离。
- l10n：新增文案三份 arb 同步。

### Step 3 —— 容灾 v2
- §3.4 全部（endpoint 域、key 轮换为一级重试、策略表、永不空手、事件、`adviseFailure`）与 §3.5（参数自适应、非流式回退）。
- `ai_chain_test.dart` 扩充（用 `adapterOverride` 注入假 adapter + 可控时钟的 `HealthBook(now:)`）：
  1. 单 key auth 错 → 换 node；多 key auth 错 → 换 key 不计 retries；
  2. endpoint 连接失败 → 同 endpoint 其它 node 被后置，**不再等待**；
  3. 429 带 retry-after（含超过上限被截断）；
  4. 5xx 按 `retries` 退避重试后换 node；
  5. 全部 key 冷却 → 仍强制发出 1 次；
  6. half-open 并发只放行 1 个探测、`release` 不泄漏（异常路径也要验证）；
  7. visible 之后失败不换家；取消不记健康；
  8. `contextOverflow` → `onCompact` → 重试；
  9. 参数被拒 → 去参重试一次且被记忆；JSON 非流式响应被正确解析；
  10. `adviseFailure` 优先级表。
- `store.dart`/`store_human.dart` 只做最小接入：展示 `FailureAdvice`、回退轻提示；不动聊天主流程。

### Step 4 —— 生图/语音并轨
- §3.3：`imageChain`（含迁移与派生 getter）、`gateway.generateImage`、`store_gen.dart` 接入、persona 覆盖前置节点；`SpeechConfig.providerId`、设备 TTS 回退与健康记录、`extraSecrets` 脱敏、`speech_page.dart` 与 `advanced_tab.dart` 调整。
- 测试：生图多 key 轮换/回退/下载失败不重生；`b64_json` 与 `url` 两种返回；语音 API 失败回退系统语音一次提示、冷却期直走系统语音；旧 `speech.*`/`imageProviderId` 迁移；脱敏覆盖语音 key。

### Step 5 —— UI 收口、文案、拓扑
- §3.6 全部落地；`flutter gen-l10n`；`test/ai_ui_test.dart` / `ai_model_picker_test.dart` 同步。
- 修拓扑（§6）与 README/README_EN 中关于“支持的协议/容灾”的描述（只改事实性内容）。

---

## 5. 验收清单（全部满足才算完成）

- [ ] `flutter analyze --no-pub --no-fatal-infos` errors/warnings 为 0；`flutter test --no-pub` 全绿；l10n 已生成且三份 arb key 一致。
- [ ] 代码库中不再出现 `ProviderKind.gemini` / `_GeminiAdapter` / `feedGemini` / `geminiContents`；旧 gemini 数据与旧备份可无损升级（有测试）。
- [ ] 粘贴 `https://host`、`https://host/v1`、`https://host/v1/chat/completions`、`…/v1/responses`、`…/v1/messages`、`https://api.deepseek.com/anthropic`、`https://generativelanguage.googleapis.com/v1beta` 都能被自动归入正确协议并通过检测（假网关测试覆盖）。
- [ ] 一次检测最多 2 次 GET + 3 次 POST；取消立即停止；草稿 key 不进 HealthBook；日志无明文 key。
- [ ] 同一 endpoint 连不上时，链上其余同 endpoint 节点不会再各等一遍超时（测试断言耗时/调用次数）。
- [ ] 全部 key 冷却时用户发送仍会真实发出一次请求。
- [ ] 生图支持多 key 轮换与链回退；语音 API 失败自动回退设备 TTS 且不改持久化设置。
- [ ] L0 向导只需地址 + key；所有 L2 旧字段仍可编辑、仍生效。
- [ ] 无新增对 `lib/data/store*.dart` 聊天主流程的无关改动。

---

## 6. 拓扑与依赖文档更新（最后一步）

若 cc-gateway MCP 可用，用 `topology/coverage` 核对；否则手改 JSON 并写个小脚本校验“每个 `code_anchors.path` 存在、每个 `symbols` 能在文件中 grep 到”。

- `.cc-topology/leaves/services-ai.json`：删除 `services-ai-client`（`ai_client.dart` 已删）及指向它的边；新增 `services-ai-gateway`（`gateway.dart`, `router.dart`, `health.dart`, `request_log.dart`, `endpoint_probe.dart`/`endpoint_detect.dart`, `model_params.dart`）；`services-ai-generation` 补 `gateway.generateImage` 与 speech 回退；`services-ai-engine` 摘要去掉 Gemini；`services-ai-config` 补 `imageChain`、`kindAuto`。边：`gateway → chain/router/health/engine/config`、`generation → gateway`。
- `.cc-topology/leaves/client-ui.json`：登记 `lib/ui/ai/*`（`provider_wizard`、`chain_tab`、`advanced_tab`、`key_pool_page`、`node_params_sheet`、`route_preview`、`ai_diagnostics_page`、`providers_tab`）。
- `.cc-topology/dependencies.json` 的 `ai-provider-apis`：改为“OpenAI Chat / OpenAI Responses / Anthropic Messages + `/images/generations` + `/audio/speech`”，去掉 Gemini 原生。
- `.cc-topology/probe.json`：只写你**真实跑过**的探测证据；没跑就不写。

---

## 7. 明确不做（防止范围蔓延）

- 运行期“静默协议自愈”（失败后自动换协议并改写配置）——只提供手动“重新检测”。
- Gemini/Vertex 原生协议、Azure OpenAI 的 deployment 路径与 `api-version`（用户可用高级里的绝对 URL + extraHeaders 自行解决）。
- 生图的 `/images/edits`、经聊天协议返回图片的“多模态出图”、视频生成、embedding、Realtime/WebSocket、STT。
- Anthropic prompt caching、批处理 API、Responses 的服务端会话状态（`previous_response_id`）。
- 按上下文窗口预先跳过“太小”的 node（可作为后续优化）。
- 健康状态持久化（保持会话内存级）。
- 重写聊天主流程、压缩算法、人性化层、UI 皮肤。

---

## 8. 汇报格式

每步完成后输出：改动文件清单、迁移/兼容点、测试新增与结果（原样贴 analyze/test 摘要，未运行请明说）、遗留的 `[待核]` 项与你的裁决。遇到与本文冲突的源码事实，以源码为准并在汇报里说明偏离理由。
