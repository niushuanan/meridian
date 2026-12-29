---
name: local-development
description: 查本机进程、Token、账号额度与仓库状态，按授权开展开发和定向验证。
---
先用 meridian_memory_snapshot、meridian_token_stats、meridian_accounts_status 查询相关数据。区分物理占用、系统压力、缓存读写和净新增，费用是标价，额度要看更新时间。不要把某天的用量直接归因于单个任务。核实目标目录和项目规范，用只读工具看源码、测试和调用方。按用户授权修改，串行构建，核查用户能否完成操作。分开报告通过、失败和未测范围。
