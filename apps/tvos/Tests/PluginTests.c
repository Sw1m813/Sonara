#include "../SonaraTV/PluginRuntime.h"
#include <assert.h>
#include <stdlib.h>
#include <string.h>

// 最小 prelude：只提供 C 驱动需要的 __tvResult。
static const char *kPrelude = "globalThis.__tvResult=(s)=>__host('result',s);";

static const char *gModule = NULL;
static int gModuleRequests = 0;

static char *stub_host(const char *op, const char *json, size_t len, int *error, size_t *out_len) {
    (void)json; (void)len; (void)out_len;
    if (!strcmp(op, "module")) {
        gModuleRequests++;
        if (!gModule) { *error = 1; return strdup("module not found"); }
        return strdup(gModule);
    }
    if (!strcmp(op, "poll")) return strdup("none");
    *error = 1;
    return strdup("unsupported");
}

static char *run(const char *module, const char *input) {
    gModule = module;
    gModuleRequests = 0;
    return sonara_tv_run_host(kPrelude, input, stub_host);
}

int main(void) {
    // 正常调用与模块加载
    char *result = run("export function search(){return {tracks:[{id:'1'}]}}; export function stream(){}",
                       "{\"op\":\"search\",\"args\":{},\"entry\":\"index.js\"}");
    assert(result && !strcmp(result, "{\"tracks\":[{\"id\":\"1\"}]}"));
    assert(gModuleRequests == 1);
    free(result);

    // check 只验证入口导出
    result = run("export function search(){} export function stream(){}",
                 "{\"op\":\"check\",\"args\":{},\"entry\":\"index.js\"}");
    assert(result && !strcmp(result, "{\"ok\":true,\"signIn\":false}"));
    free(result);

    // 缺少 stream 导出 → 驱动 catch 后返回错误对象
    result = run("export function search(){}",
                 "{\"op\":\"search\",\"args\":{},\"entry\":\"index.js\"}");
    assert(result && strstr(result, "__tvError"));
    free(result);

    // 模块不存在 → 加载失败被驱动转成错误对象
    result = run(NULL, "{\"op\":\"check\",\"args\":{},\"entry\":\"index.js\"}");
    assert(result && strstr(result, "__tvError"));
    free(result);

    // 死循环被预算中断
    assert(!run("while(true){} export function search(){} export function stream(){}",
                "{\"op\":\"check\",\"args\":{},\"entry\":\"index.js\"}"));
    // 无限微任务链被任务数上限中断
    assert(!run("const spin=()=>Promise.resolve().then(spin);"
                "export function search(){return spin()}; export function stream(){}",
                "{\"op\":\"search\",\"args\":{},\"entry\":\"index.js\"}"));
    return 0;
}
