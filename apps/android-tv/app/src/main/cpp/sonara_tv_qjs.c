// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <time.h>

#include "qjs_shim.c"

#define TV_JS_SLICE_MS 5000
#define TV_DEFAULT_TIMEOUT_MS 150000
#define TV_MAX_RESULT (8u << 20)
#define TV_MAX_INPUT (64u << 10)
#define TV_MAX_JOBS 100000

typedef struct {
    qjs_t *vm;
    JNIEnv *env;
    jobject callback;
    jmethodID on_host_call;
    char *result;
    size_t result_len;
    int failed;
} Invocation;

static char *copy_byte_array(JNIEnv *env, jbyteArray arr, size_t *out_len) {
    if (!arr) {
        if (out_len) *out_len = 0;
        return NULL;
    }
    jsize n = (*env)->GetArrayLength(env, arr);
    if (n < 0) {
        if (out_len) *out_len = 0;
        return NULL;
    }
    char *buf = (char *)malloc((size_t)n + 1);
    if (!buf) {
        if (out_len) *out_len = 0;
        return NULL;
    }
    if (n > 0) {
        (*env)->GetByteArrayRegion(env, arr, 0, n, (jbyte *)buf);
    }
    buf[n] = '\0';
    if (out_len) *out_len = (size_t)n;
    return buf;
}

static jbyteArray make_byte_array(JNIEnv *env, const char *data, size_t len) {
    jbyteArray arr = (*env)->NewByteArray(env, (jsize)len);
    if (!arr) return NULL;
    if (len > 0 && data) {
        (*env)->SetByteArrayRegion(env, arr, 0, (jsize)len, (const jbyte *)data);
    }
    return arr;
}

static char *call_kotlin_host(Invocation *call, const char *op, const char *json, size_t size,
                              int *out_error, size_t *out_len) {
    JNIEnv *env = call->env;
    if (out_error) *out_error = 1;
    if (out_len) *out_len = 0;

    jstring j_op = (*env)->NewStringUTF(env, op ? op : "");
    jbyteArray j_json = make_byte_array(env, json, size);
    jintArray j_err = (*env)->NewIntArray(env, 1);
    if (!j_op || !j_json || !j_err) {
        if (j_op) (*env)->DeleteLocalRef(env, j_op);
        if (j_json) (*env)->DeleteLocalRef(env, j_json);
        if (j_err) (*env)->DeleteLocalRef(env, j_err);
        if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
        return NULL;
    }
    jint zero = 0;
    (*env)->SetIntArrayRegion(env, j_err, 0, 1, &zero);

    jbyteArray j_reply = (jbyteArray)(*env)->CallObjectMethod(
        env, call->callback, call->on_host_call, j_op, j_json, j_err);

    jboolean threw = (*env)->ExceptionCheck(env);
    if (threw) {
        (*env)->ExceptionClear(env);
    }

    jint err_val = 0;
    (*env)->GetIntArrayRegion(env, j_err, 0, 1, &err_val);

    size_t reply_len = 0;
    char *reply = NULL;
    if (!threw && j_reply) {
        reply = copy_byte_array(env, j_reply, &reply_len);
    }

    if (j_reply) (*env)->DeleteLocalRef(env, j_reply);
    (*env)->DeleteLocalRef(env, j_op);
    (*env)->DeleteLocalRef(env, j_json);
    (*env)->DeleteLocalRef(env, j_err);

    if (out_error) *out_error = (threw || err_val != 0 || !reply) ? 1 : 0;
    if (out_len) *out_len = reply_len;
    return reply;
}

static void bridge(int64_t id, const char *op, const char *json, size_t size) {
    Invocation *call = (Invocation *)(intptr_t)id;
    if (!call) return;
    if (!strcmp(op, "result")) {
        if (!call->result && size <= TV_MAX_RESULT) {
            call->result = (char *)malloc(size + 1);
            if (call->result) {
                if (size > 0) memcpy(call->result, json, size);
                call->result[size] = '\0';
                call->result_len = size;
            } else {
                call->failed = 1;
            }
        } else {
            call->failed = 1;
        }
        return;
    }

    int error = 0;
    size_t out_len = 0;
    char *reply = call_kotlin_host(call, op, json, size, &error, &out_len);
    if (!reply) {
        static const char msg[] = "host call failed";
        qjs_reply(call->vm, msg, sizeof(msg) - 1, 1);
        return;
    }
    qjs_reply(call->vm, reply, out_len, error);
    free(reply);
    // Reset JS slice after blocking network/disk host calls.
    qjs_set_budget(call->vm, TV_JS_SLICE_MS);
}

static void sleep_ms(long ms) {
    if (ms <= 0) return;
    struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };
    while (nanosleep(&ts, &ts) != 0) {}
}

static int run_js(qjs_t *vm, const char *src, size_t len, const char *name) {
    qjs_set_budget(vm, TV_JS_SLICE_MS);
    return qjs_eval(vm, src, len, name);
}

static char *run_with_timeout(JNIEnv *env, jobject callback, jmethodID on_host_call,
                              const char *prelude, size_t prelude_len,
                              const char *input, size_t input_len,
                              int timeout_ms, size_t *out_result_len) {
    if (out_result_len) *out_result_len = 0;
    if (!prelude || !input || !callback || !on_host_call) return NULL;
    if (prelude_len == 0 || input_len == 0 || input_len > TV_MAX_INPUT) return NULL;
    if (timeout_ms <= 0) timeout_ms = TV_DEFAULT_TIMEOUT_MS;

    Invocation call;
    memset(&call, 0, sizeof(call));
    call.env = env;
    call.callback = callback;
    call.on_host_call = on_host_call;
    call.vm = qjs_new((int64_t)(intptr_t)&call, 256u << 20, 512u << 10, bridge);
    if (!call.vm) return NULL;

    // 1. Global environment: console / timers / URL / fetch / host
    if (run_js(call.vm, prelude, prelude_len, "prelude.js")) goto done;

    // 2. Invocation input (valid JSON literal)
    {
        size_t cap = input_len + 32;
        char *assign = (char *)malloc(cap);
        if (!assign) goto done;
        int n = snprintf(assign, cap, "globalThis.__tvInput=%s;", input);
        int bad = n <= 0 || (size_t)n >= cap || run_js(call.vm, assign, (size_t)n, "input.js");
        free(assign);
        if (bad) goto done;
    }

    // 3. Driver: import entry module and execute exported op
    static const char driver[] =
        "(async()=>{"
        "const input=globalThis.__tvInput;"
        "const m=await import(input.entry||'index.js');"
        "if(typeof m.search!=='function'||typeof m.stream!=='function')"
        "throw new Error('plugin must export search and stream');"
        "const ops=Object.keys(m).filter(k=>typeof m[k]==='function');"
        "const out=input.op==='check'"
        "?{ok:true,signIn:typeof m.signIn==='function',lyrics:typeof m.lyrics==='function'||typeof m.lookupLyrics==='function',ops}"
        ":input.op==='lyrics'"
        "?(typeof m.lyrics==='function'?await m.lyrics(input.args||{}):(typeof m.lookupLyrics==='function'?await m.lookupLyrics(input.args||{}):null))"
        ":(typeof m[input.op]==='function'?await m[input.op](input.args||{}):null);"
        "__tvResult(JSON.stringify(input.op==='signIn'?{ok:out!=null}:(out===undefined?null:out)));"
        "})().catch(e=>__tvResult(JSON.stringify({__tvError:{"
        "message:String(e&&e.message||e),code:String(e&&e.code||''),"
        "stack:String(e&&e.stack||'')}})));";
    if (run_js(call.vm, driver, sizeof(driver) - 1, "tv.js")) goto done;

    // 4. Event loop: drain Promise microtasks; poll host timers when idle.
    int64_t deadline = now_ms() + timeout_ms;
    int jobs = 0;
    while (!call.result && !call.failed) {
        for (;;) {
            qjs_set_budget(call.vm, TV_JS_SLICE_MS);
            JSContext *ctx = NULL;
            int r = JS_ExecutePendingJob(call.vm->rt, &ctx);
            if (r == 0) break;
            if (r < 0 || ++jobs > TV_MAX_JOBS) {
                call.failed = 1;
                break;
            }
            if (call.result || call.failed) break;
        }
        if (call.result || call.failed) break;
        if (now_ms() >= deadline) {
            call.failed = 1;
            break;
        }
        int error = 0;
        size_t poll_len = 0;
        char *poll = call_kotlin_host(&call, "poll", "{}", 2, &error, &poll_len);
        if (!poll) {
            call.failed = 1;
            break;
        }
        if (!error && poll_len > 5 && !strncmp(poll, "fire ", 5)) {
            int tid = atoi(poll + 5);
            free(poll);
            char fire[48];
            int n = snprintf(fire, sizeof(fire), "__tv.fire(%d)", tid);
            if (n <= 0 || run_js(call.vm, fire, (size_t)n, "timer.js")) {
                call.failed = 1;
                break;
            }
            continue;
        }
        if (!error && poll_len > 5 && !strncmp(poll, "wait ", 5)) {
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
    if (call.failed || !call.result) {
        free(call.result);
        return NULL;
    }
    if (out_result_len) *out_result_len = call.result_len;
    return call.result;
}

JNIEXPORT jbyteArray JNICALL
Java_com_sw1m813_sonara_tv_plugin_QuickJsBridge_nativeRun(
    JNIEnv *env,
    jclass cls,
    jbyteArray j_prelude,
    jbyteArray j_input,
    jobject j_callback,
    jint timeout_ms
) {
    (void)cls;
    if (!j_prelude || !j_input || !j_callback) return NULL;
    jclass cb_cls = (*env)->GetObjectClass(env, j_callback);
    if (!cb_cls) return NULL;
    jmethodID on_host_call = (*env)->GetMethodID(env, cb_cls, "onHostCall", "(Ljava/lang/String;[B[I)[B");
    (*env)->DeleteLocalRef(env, cb_cls);
    if (!on_host_call) return NULL;

    size_t prelude_len = 0, input_len = 0;
    char *prelude = copy_byte_array(env, j_prelude, &prelude_len);
    char *input = copy_byte_array(env, j_input, &input_len);
    size_t result_len = 0;
    char *result = run_with_timeout(env, j_callback, on_host_call, prelude, prelude_len,
                                    input, input_len, (int)timeout_ms, &result_len);
    free(prelude);
    free(input);

    if (!result) return NULL;
    jbyteArray out = make_byte_array(env, result, result_len);
    free(result);
    return out;
}
