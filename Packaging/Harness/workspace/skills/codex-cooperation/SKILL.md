---
name: codex-cooperation
description: 查找、阅读和引导 Codex 线程，在用户要求下恢复任务或新开对话。
---
先用 meridian_codex_threads 核实线程、目录和最近更新时间。用 meridian_codex_relay 的 read 读取必要问答，需完整原文时传 allMessages=true。用户明确要求引导、续跑或新开时，提供准确目标、用户边界、已完成事项和下一步。用对应动作请求审批。不要附带凭据、工具流水或整段历史。拒绝或仅复制时不得发送。忙碌时不要重复续跑。根据 delivered、queued_in_ui 和 via 分清已接管、已引导或仅排队，再核对线程进度和交付结果。
