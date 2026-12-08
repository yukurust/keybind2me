// Obsidian のプロセスに読み込んで、編集画面の入力ソースを切り替える。
#include <node_api.h>
#include <CoreFoundation/CoreFoundation.h>
#include <Carbon/Carbon.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>

int input_source_current(char *id, size_t id_len, int *ascii);
int input_source_select(const char *id);
int input_source_abc(void);
int input_source_restore(void);

static napi_value js_string(napi_env env, const char *text) {
    napi_value value;
    napi_create_string_utf8(env, text ? text : "", NAPI_AUTO_LENGTH, &value);
    return value;
}

static napi_value js_current(napi_env env, napi_callback_info info) {
    char id[256];
    char line[280];
    int ascii = 0;
    (void)info;
    if (input_source_current(id, sizeof id, &ascii) != 0) {
        napi_throw_error(env, NULL, "current input source unavailable");
        return NULL;
    }
    snprintf(line, sizeof line, "%s\t%s", id, ascii ? "ascii" : "ime");
    return js_string(env, line);
}

static napi_value js_abc(napi_env env, napi_callback_info info) {
    (void)info;
    if (input_source_abc() != 0) {
        napi_throw_error(env, NULL, "failed to select ABC");
        return NULL;
    }
    return js_current(env, info);
}

static napi_value js_restore(napi_env env, napi_callback_info info) {
    int rc;
    (void)info;
    rc = input_source_restore();
    if (rc == 2) return js_string(env, "");
    if (rc != 0) {
        napi_throw_error(env, NULL, "failed to restore input source");
        return NULL;
    }
    return js_current(env, info);
}

static napi_value js_select(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv;
    char id[256];
    size_t len = 0;
    napi_get_cb_info(env, info, &argc, &argv, NULL, NULL);
    if (argc < 1) {
        napi_throw_error(env, NULL, "select requires an input source id");
        return NULL;
    }
    if (napi_get_value_string_utf8(env, argv, id, sizeof id, &len) != napi_ok || len == 0) {
        napi_throw_error(env, NULL, "invalid input source id");
        return NULL;
    }
    if (input_source_select(id) != 0) {
        napi_throw_error(env, NULL, "failed to select input source");
        return NULL;
    }
    return js_current(env, info);
}

// 入力ソースが外から変わったときに JS へ知らせる。
// 分散通知は、登録したプロセスのメインスレッドの run loop に届く。
// Obsidian では JS が動くスレッドがメインスレッドなので、そのまま登録する。
static napi_threadsafe_function g_tsfn = NULL;
static bool g_watching = false;
static napi_env g_hook_env = NULL;
static int g_token;

static void on_source_changed(CFNotificationCenterRef center, void *observer, CFNotificationName name,
                              const void *object, CFDictionaryRef user_info) {
    (void)center; (void)observer; (void)name; (void)object; (void)user_info;
    if (g_tsfn) napi_call_threadsafe_function(g_tsfn, NULL, napi_tsfn_nonblocking);
}

static void stop_watch(void) {
    if (!g_watching) return;
    g_watching = false;
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDistributedCenter(), (const void *)&g_token,
                                       kTISNotifySelectedKeyboardInputSourceChanged, NULL);
    if (g_tsfn) {
        napi_release_threadsafe_function(g_tsfn, napi_tsfn_release);
        g_tsfn = NULL;
    }
}

static void cleanup_hook(void *arg) {
    (void)arg;
    stop_watch();
}

static void call_js(napi_env env, napi_value callback, void *context, void *data) {
    napi_value undefined;
    (void)context; (void)data;
    if (!env || !callback) return;
    napi_get_undefined(env, &undefined);
    if (napi_call_function(env, undefined, callback, 0, NULL, NULL) == napi_pending_exception) {
        napi_value err;
        napi_get_and_clear_last_exception(env, &err);
    }
}

static napi_value js_unwatch(napi_env env, napi_callback_info info) {
    (void)env; (void)info;
    stop_watch();
    return NULL;
}

static napi_value js_watch(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value argv;
    napi_value name;
    napi_valuetype type;
    stop_watch();
    napi_get_cb_info(env, info, &argc, &argv, NULL, NULL);
    if (argc < 1 || napi_typeof(env, argv, &type) != napi_ok || type != napi_function) {
        napi_throw_error(env, NULL, "watch requires a callback");
        return NULL;
    }
    napi_create_string_utf8(env, "keybind2me-input-source", NAPI_AUTO_LENGTH, &name);
    if (napi_create_threadsafe_function(env, argv, NULL, name, 0, 1, NULL, NULL, NULL, call_js, &g_tsfn) != napi_ok) {
        napi_throw_error(env, NULL, "failed to create watcher");
        return NULL;
    }
    napi_unref_threadsafe_function(env, g_tsfn);
    if (g_hook_env != env) {
        napi_add_env_cleanup_hook(env, cleanup_hook, NULL);
        g_hook_env = env;
    }
    CFNotificationCenterAddObserver(CFNotificationCenterGetDistributedCenter(), (const void *)&g_token,
                                    on_source_changed, kTISNotifySelectedKeyboardInputSourceChanged, NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    g_watching = true;
    return NULL;
}

static void export_fn(napi_env env, napi_value exports, const char *name, napi_callback cb) {
    napi_value fn;
    napi_create_function(env, name, NAPI_AUTO_LENGTH, cb, NULL, &fn);
    napi_set_named_property(env, exports, name, fn);
}

NAPI_MODULE_INIT() {
    export_fn(env, exports, "current", js_current);
    export_fn(env, exports, "abc", js_abc);
    export_fn(env, exports, "restore", js_restore);
    export_fn(env, exports, "select", js_select);
    export_fn(env, exports, "watch", js_watch);
    export_fn(env, exports, "unwatch", js_unwatch);
    return exports;
}
