<div align="center">

# 彼岸双生

一个 Telegram 风格的沉浸式 AI 聊天应用.

[![CI](https://github.com/Celvra/paradise/actions/workflows/ci.yml/badge.svg)](https://github.com/Celvra/paradise/actions/workflows/ci.yml)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL%20v3-blue.svg)](LICENSE)
[![Platform: Android](https://img.shields.io/badge/Platform-Android-3DDC84.svg)](https://developer.android.com)

[English](README_EN.md)

</div>

> [!NOTE]
> 本项目复活成功。

---

## 它包含什么

- 类 SillyTavern 的人设/角色卡，包括 AI 和您自己。
- 沉浸式聊天，您可以像与正常人聊天一样与 AI 聊天。
- 好感度系统，您需要与新角色渐渐建立感情。
- 持久性记忆，内置的 memory 系统可以让 AI 新建或编辑长久记忆。
- 工作区。给 AI 一个自己的目录，内置 Alpine Linux 终端，可以执行命令、搜索文件、查看图片，并用统一补丁修改多个文件；写入前你会先看到完整改动。
- 兜底链：模型在回复开始前失败时，可尝试备用模型。
- Agent 模式，显示 AI 的工具调用过程和思考过程。
- 导出角色卡、记忆。后续将加入会话导出功能等。
- 支持 OpenAI Chat Completions（含各类兼容服务）、OpenAI Responses、Anthropic Messages，支持模型多模态输入
- 从 models.dev 拉取模型元数据。

还有更多功能，等待您发现。

### 沉浸式聊天

为了您更好的沉浸体验，本项目提供了:

- 错别字系统。AI 会有时故意打错字，并撤回修正。
- 表情系统。AI 会在合适的时间发送合适的表情包，同时也会收集您发送的表情入库。当然您可以手动操作。
- 主动发信。AI 会调用主动发信工具，设定下一次主动发信时间，以自动查岗、自动破冰。
- 截断信息。AI 将像人类一样发多条消息以模拟打字间隙。
- 读消息节奏。AI 会先"读"一会儿您的消息再回复，气泡之间也有停顿，全局可调快慢。
- 回复后跟进。一次回复结束后 AI 会自己掷骰，决定要不要在几分钟到几小时后接着这个话题再说一句。
- 快速调整。您可以快捷调整 AI 的输出风格。可选简短、标准、随意。
- 在线状态。AI 可以改变自己的在线状态，以实现 已读不回，离开，请勿打扰。
- 评分。在聊天过程中，AI 将自动学习您对当前轮对话的态度，并自我微调风格和调整发信频率。

## AI 配置

1. 打开 **设置 → AI → 服务商 → 添加服务商**，选择预设或输入自定义地址，再填 API Key。向导会检测连通性、获取模型列表并尝试发送测试消息。检查失败也可以保存。
2. 在 **兜底链 → 添加模型**中选择主模型，按顺序添加备用模型。列表未加载时，也可以在服务商详情里手动填写模型 ID。

- **兜底链**：跳过不存在、已停用或没有可用 Key 的服务商。回复已经开始后若失败，会保留已有内容，不会换模型续写。
- **超时与冷却**：**高级**中的默认超时为等响应头 20 秒、等首个流事件 45 秒、事件之间空闲 60 秒，不限总时长。推理事件也算活动。故障冷却将反复失败的节点暂时排到队尾，可清除或关闭。
- **多 Key**：同一服务商可管理多个带标签的 Key。遇到鉴权、额度或限流错误，聊天可先尝试另一个已启用的 Key，再换节点。
- **请求日志**：可在 **高级**中开关日志、复制或清空内存中最多 100 条近期脱敏记录。分享前请检查复制的内容。

### 密钥与备份

用专门的 API Key 字段填写密钥，不要把密钥放进地址、自定义请求头或请求体。密钥保存在本机，应用不额外加密。

旧版 JSON 备份、含 `backup.json` 的旧 ZIP 以及本机完整快照可能含明文密钥。v2 归档（包括上传至 WebDAV/S3 的归档）不包含单独保存的服务商 Key 或远程备份登录凭据，在新安装上恢复后需重新填写。v2 仍可包含自定义请求头等配置和聊天内容，请勿随意分享。

## 贡献指南

请参考 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 致谢

- [Kelivo](https://github.com/Chevey339/kelivo)  ToolCall、MCP 参考、PRoot 容器、沙箱.
- [SillyTavern](https://github.com/SillyTavern/SillyTavern)  人设卡参考
- [Telegram Android](https://github.com/DrKLO/Telegram)     UI/UX，移植到 Flutter。

### 翻译致谢

- 殘月 (English, 简体中文, 繁體中文)

## 许可

GNU Affero General Public License v3.0，即 AGPL v3.

开发者殘月。您不得在不开源代码的前提下二次分发和商业化本项目。完整条款见 [LICENSE](LICENSE)。

## 社区

我们仅提供以下官方交流渠道，除此之外的交流社区均为非官方渠道，请谨慎鉴别。

QQ 群：272298906
https://qm.qq.com/q/BeQPYWuzVS

Discord
https://discord.gg/aQaNUHPsw
