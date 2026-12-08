// Obsidian のプロセスに読み込んで、編集画面の入力ソースを切り替える。
#include <node_api.h>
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
    return exports;
}
