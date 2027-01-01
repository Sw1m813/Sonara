// SPDX-License-Identifier: GPL-3.0-or-later
#include "PluginRuntime.h"
#include "../../../packages/sonara_native/qjs_shim.c"
#include <stdio.h>

// 每次调用一个全新的 QuickJS 虚拟机。JS 侧的全局环境（fetch / URL / host）
// 由 prelude 提供；模块加载、网络、文件、设置与定时器都通过宿主回调完成。
//
// 宿主回调在本线程同步执行（网络等待在 Swift 内阻塞）。每次宿主往返后重置
// JS 的时间片，让下载/解密等待不计入单次 JS 执行的预算；整体调用仍有上限。
// 输入输出都是 JSON，不拼接进可执行源码（__tvInput 是合法 JSON 字面量）。

#define TV_JS_SLICE_MS 5000
#define TV_RUN_TIMEOUT_MS 150000
#define TV_MAX_RESULT (8u << 20)
#define TV_MAX_INPUT (64u << 10)
#define TV_MAX_JOBS 100000

typedef struct {
    qjs_t *vm;
    sonara_tv_host_fn host;
    char *result;
    int failed;
} Invocation;

static void bridge(int64_t id, const char *op, const char *json, size_t size) {
    Invocation *call = (Invocation *)(intptr_t)id;
    if (!call) return;
    if (!strcmp(op, "result")) {
        if (!call->result && size <= TV_MAX_RESULT) call->result = strndup(json, size);
        else call->failed = 1;
        return;
    }
    int error = 0;
    size_t out_len = 0;
    char *reply = call->host ? call->host(op, json, size, &error, &out_len) : NULL;
    if (!reply) {
        static const char msg[] = "host call failed";
        qjs_reply(call->vm, msg, sizeof(msg) - 1, 1);
        return;
    }
    qjs_reply(call->vm, reply, out_len ? out_len : strlen(reply), error);
    free(reply);
    // 网络/磁盘等待后重新开始 JS 时间片。
    qjs_set_budget(call->vm, TV_JS_SLICE_MS);
}

static void sleep_ms(long ms) {
    if (ms <= 0) return;
    struct timespec ts = {ms / 1000, (ms % 1000) * 1000000L};
    while (nanosleep(&ts, &ts) != 0) {}
}

static int run_js(qjs_t *vm, const char *src, size_t len, const char *name) {
    qjs_set_budget(vm, TV_JS_SLICE_MS);
    return qjs_eval(vm, src, len, name);
}

static char *run_with_timeout(const char *prelude, const char *input, sonara_tv_host_fn host, int timeout_ms) {
    if (!prelude || !input || !host) return NULL;
    size_t prelude_len = strlen(prelude), input_len = strlen(input);
    if (prelude_len == 0 || input_len == 0 || input_len > TV_MAX_INPUT) return NULL;

    Invocation call = {0};
    call.host = host;
    call.vm = qjs_new((int64_t)(intptr_t)&call, 256u << 20, 512u << 10, bridge);
    if (!call.vm) return NULL;

    // 1. 全局环境：console / timers / URL / fetch / host
    if (run_js(call.vm, prelude, prelude_len, "prelude.js")) goto done;

    // 2. 本次调用的输入（JSON 本身是合法的 JS 字面量）
    {
        size_t cap = input_len + 32;
        char *assign = malloc(cap);
        if (!assign) goto done;
        int n = snprintf(assign, cap, "globalThis.__tvInput=%s;", input);
        int bad = n <= 0 || (size_t)n >= cap || run_js(call.vm, assign, (size_t)n, "input.js");
        free(assign);
        if (bad) goto done;
    }

    // 3. 驱动：导入入口模块并执行导出的操作
    static const char driver[] =
        "(async()=>{"
        "const input=globalThis.__tvInput;"
        "const m=await import(input.entry||'entry.js');"
        "if(typeof m.search!=='function'||typeof m.stream!=='function')"
        "throw new Error('plugin must export search and stream');"
        "const out=input.op==='check'?{ok:true,signIn:typeof m.signIn==='function'}:await m[input.op](input.args||{});"
        "__tvResult(JSON.stringify(input.op==='signIn'?{ok:out!=null}:(out===undefined?null:out)));"
        "})().catch(e=>__tvResult(JSON.stringify({__tvError:{"
        "message:String(e&&e.message||e),code:String(e&&e.code||''),"
        "stack:String(e&&e.stack||'')}})));";
    if (run_js(call.vm, driver, sizeof(driver) - 1, "tv.js")) goto done;

    // 4. 事件循环：排空 Promise 任务；没有任务时按宿主定时器等待或触发。
    int64_t deadline = now_ms() + timeout_ms;
    int jobs = 0;
    while (!call.result && !call.failed) {
        for (;;) {
            qjs_set_budget(call.vm, TV_JS_SLICE_MS);
            JSContext *ctx = NULL;
            int r = JS_ExecutePendingJob(call.vm->rt, &ctx);
            if (r == 0) break;
            if (r < 0 || ++jobs > TV_MAX_JOBS) { call.failed = 1; break; }
            if (call.result || call.failed) break;
        }
        if (call.result || call.failed) break;
        if (now_ms() >= deadline) { call.failed = 1; break; }
        int error = 0;
        size_t out_len = 0;
        char *poll = host("poll", "{}", 2, &error, &out_len);
        if (!poll) { call.failed = 1; break; }
        if (!error && !strncmp(poll, "fire ", 5)) {
            int tid = atoi(poll + 5);
            char fire[48];
            int n = snprintf(fire, sizeof(fire), "__tv.fire(%d)", tid);
            free(poll);
            if (n <= 0 || run_js(call.vm, fire, (size_t)n, "timer.js")) { call.failed = 1; break; }
            continue;
        }
        if (!error && !strncmp(poll, "wait ", 5)) {
            long ms = strtol(poll + 5, NULL, 10);
            free(poll);
            sleep_ms(ms > 250 ? 250 : ms);
            continue;
        }
        free(poll);
        call.failed = 1;
        break;
    }

done:
    qjs_free(call.vm);
    if (call.failed || !call.result) { free(call.result); return NULL; }
    return call.result;
}

char *sonara_tv_run_host(const char *prelude, const char *input, sonara_tv_host_fn host) {
    return run_with_timeout(prelude, input, host, TV_RUN_TIMEOUT_MS);
}

char *sonara_tv_run_login(const char *prelude, const char *input, sonara_tv_host_fn host) {
    return run_with_timeout(prelude, input, host, 600000);
}
