// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include <stddef.h>

// Swift 提供的宿主回调。返回 malloc 分配的字符串（由 C 层 free），
// *error 非 0 表示把它作为 JS 异常消息抛出。*out_len 为 0 时按 strlen 处理。
typedef char *(*sonara_tv_host_fn)(const char *op, const char *json, size_t len,
                                   int *error, size_t *out_len);

// 在全新的 QuickJS 虚拟机中执行一个插件调用。
// prelude 在模块导入前运行（提供 fetch/URL/host 等）；input 是 JSON：
//   {"op":"search","args":{...},"entry":"index.js"}
// 入口模块及依赖由宿主回调 op = "module" 提供。返回 JSON 结果，调用方 free。
char *sonara_tv_run_login(const char *prelude, const char *input, sonara_tv_host_fn host);
char *sonara_tv_run_host(const char *prelude, const char *input, sonara_tv_host_fn host);
