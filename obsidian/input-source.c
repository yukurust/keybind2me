// macOS の入力ソースを切り替える。外部パッケージは使わない。
//
//   input-source current
//   input-source list
//   input-source select <id>
//   input-source abc
//   input-source restore
//
// TISSelectInputSource は、呼んだプロセスのテキスト入力に効く。
// Obsidian では input-source.node を同じ関数で読み、編集画面のプロセスで切り替える。
// abc は com.apple.keylayout.ABC にする。今のソースが ASCII キーボード
// レイアウトでなければ、その id を覚えてから切り替える。
// restore は覚えた非 ASCII ソースに戻す。

#include <Carbon/Carbon.h>
#include <errno.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

static const char *k_abc = "com.apple.keylayout.ABC";

static bool valid_id(const char *id) {
    size_t n = 0;
    if (!id || !id[0]) return false;
    for (const unsigned char *p = (const unsigned char *)id; *p; p++) {
        unsigned char c = *p;
        bool ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                  (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_';
        if (!ok) return false;
        if (++n >= 256) return false;
    }
    return true;
}

static char *copy_cfstring(CFStringRef value) {
    if (!value || CFGetTypeID(value) != CFStringGetTypeID()) return NULL;
    CFIndex len = CFStringGetLength(value);
    CFIndex max = CFStringGetMaximumSizeForEncoding(len, kCFStringEncodingUTF8) + 1;
    char *buf = malloc((size_t)max);
    if (!buf) return NULL;
    if (!CFStringGetCString(value, buf, max, kCFStringEncodingUTF8)) {
        free(buf);
        return NULL;
    }
    return buf;
}

static bool is_ascii_layout(TISInputSourceRef source) {
    CFTypeRef ascii = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable);
    if (!ascii || CFGetTypeID(ascii) != CFBooleanGetTypeID() || !CFBooleanGetValue((CFBooleanRef)ascii)) {
        return false;
    }
    CFTypeRef type = TISGetInputSourceProperty(source, kTISPropertyInputSourceType);
    if (!type || CFGetTypeID(type) != CFStringGetTypeID()) return false;
    return CFStringCompare((CFStringRef)type, kTISTypeKeyboardLayout, 0) == kCFCompareEqualTo;
}

static int state_path(char *out, size_t n) {
    const char *home = getenv("HOME");
    int wrote;
    if (!home || !home[0]) return -1;
    wrote = snprintf(out, n, "%s/.config/keybind2me/last-non-ascii-input-source", home);
    if (wrote < 0 || (size_t)wrote >= n) return -1;
    return 0;
}

static int ensure_dir(void) {
    const char *home = getenv("HOME");
    char path[1024];
    int wrote;
    if (!home || !home[0]) return -1;
    wrote = snprintf(path, sizeof path, "%s/.config", home);
    if (wrote < 0 || (size_t)wrote >= sizeof path) return -1;
    if (mkdir(path, 0755) != 0 && errno != EEXIST) return -1;
    wrote = snprintf(path, sizeof path, "%s/.config/keybind2me", home);
    if (wrote < 0 || (size_t)wrote >= sizeof path) return -1;
    if (mkdir(path, 0755) != 0 && errno != EEXIST) return -1;
    return 0;
}

static int save_id(const char *id) {
    char path[1024];
    char tmp[1100];
    FILE *file;
    int wrote;
    if (!valid_id(id) || ensure_dir() != 0 || state_path(path, sizeof path) != 0) return -1;
    wrote = snprintf(tmp, sizeof tmp, "%s.tmp", path);
    if (wrote < 0 || (size_t)wrote >= sizeof tmp) return -1;
    file = fopen(tmp, "w");
    if (!file) return -1;
    if (fprintf(file, "%s\n", id) < 0) {
        fclose(file);
        return -1;
    }
    if (fclose(file) != 0) return -1;
    if (rename(tmp, path) != 0) return -1;
    return 0;
}

static int load_id(char *out, size_t n) {
    char path[1024];
    FILE *file;
    size_t len;
    if (state_path(path, sizeof path) != 0) return -1;
    file = fopen(path, "r");
    if (!file) return -1;
    if (!fgets(out, (int)n, file)) {
        fclose(file);
        return -1;
    }
    fclose(file);
    len = strlen(out);
    while (len > 0 && (out[len - 1] == '\n' || out[len - 1] == '\r')) out[--len] = '\0';
    if (!valid_id(out)) return -1;
    return 0;
}

static TISInputSourceRef copy_source(const char *id, Boolean include_all) {
    CFStringRef cf;
    const void *keys[] = {kTISPropertyInputSourceID};
    const void *vals[1];
    CFDictionaryRef props;
    CFArrayRef list;
    TISInputSourceRef found = NULL;
    if (!valid_id(id)) return NULL;
    cf = CFStringCreateWithCString(kCFAllocatorDefault, id, kCFStringEncodingUTF8);
    if (!cf) return NULL;
    vals[0] = cf;
    props = CFDictionaryCreate(kCFAllocatorDefault, keys, vals, 1,
                               &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    list = props ? TISCreateInputSourceList(props, include_all) : NULL;
    if (list && CFArrayGetCount(list) > 0) {
        found = (TISInputSourceRef)CFArrayGetValueAtIndex(list, 0);
        if (found) CFRetain(found);
    }
    if (list) CFRelease(list);
    if (props) CFRelease(props);
    CFRelease(cf);
    return found;
}

int input_source_current(char *id, size_t id_len, int *ascii) {
    TISInputSourceRef source;
    char *copied;
    if (!id || id_len == 0) return 1;
    source = TISCopyCurrentKeyboardInputSource();
    if (!source) return 1;
    copied = copy_cfstring((CFStringRef)TISGetInputSourceProperty(source, kTISPropertyInputSourceID));
    if (!copied) {
        CFRelease(source);
        return 1;
    }
    if (strlen(copied) >= id_len) {
        free(copied);
        CFRelease(source);
        return 1;
    }
    memcpy(id, copied, strlen(copied) + 1);
    if (ascii) *ascii = is_ascii_layout(source) ? 1 : 0;
    free(copied);
    CFRelease(source);
    return 0;
}

int input_source_select(const char *id) {
    TISInputSourceRef source;
    OSStatus err;
    if (!valid_id(id)) return 1;
    source = copy_source(id, false);
    if (!source) source = copy_source(id, true);
    if (!source) return 1;
    err = TISSelectInputSource(source);
    CFRelease(source);
    return err == noErr ? 0 : 1;
}

int input_source_abc(void) {
    char id[256];
    int ascii = 0;
    if (input_source_current(id, sizeof id, &ascii) == 0 && !ascii) {
        if (save_id(id) != 0) return 1;
    }
    return input_source_select(k_abc);
}

int input_source_restore(void) {
    char id[256];
    if (load_id(id, sizeof id) != 0) return 2;
    return input_source_select(id);
}

#ifndef INPUT_SOURCE_ADDON

static void usage(void) {
    fprintf(stderr, "usage: input-source current | list | abc | restore | select <id>\n");
}

static int cmd_current(void) {
    char id[256];
    int ascii = 0;
    if (input_source_current(id, sizeof id, &ascii) != 0) return 1;
    printf("%s\t%s\n", id, ascii ? "ascii" : "ime");
    return 0;
}

static int cmd_list(void) {
    CFArrayRef list = TISCreateInputSourceList(NULL, false);
    CFIndex i, count;
    if (!list) return 1;
    count = CFArrayGetCount(list);
    for (i = 0; i < count; i++) {
        TISInputSourceRef source = (TISInputSourceRef)CFArrayGetValueAtIndex(list, i);
        char *id = copy_cfstring((CFStringRef)TISGetInputSourceProperty(source, kTISPropertyInputSourceID));
        if (!id) continue;
        printf("%s\t%s\n", id, is_ascii_layout(source) ? "ascii" : "ime");
        free(id);
    }
    CFRelease(list);
    return 0;
}

int main(int argc, char **argv) {
    if (argc == 2 && strcmp(argv[1], "current") == 0) return cmd_current();
    if (argc == 2 && strcmp(argv[1], "list") == 0) return cmd_list();
    if (argc == 2 && strcmp(argv[1], "abc") == 0) {
        if (input_source_abc() != 0) return 1;
        printf("%s\n", k_abc);
        return 0;
    }
    if (argc == 2 && strcmp(argv[1], "restore") == 0) {
        char id[256];
        int rc = input_source_restore();
        if (rc == 2) return 0;
        if (rc != 0) return 1;
        if (input_source_current(id, sizeof id, NULL) != 0) return 1;
        printf("%s\n", id);
        return 0;
    }
    if (argc == 3 && strcmp(argv[1], "select") == 0) {
        if (input_source_select(argv[2]) != 0) {
            fprintf(stderr, "input source not found: %s\n", argv[2]);
            return 1;
        }
        printf("%s\n", argv[2]);
        return 0;
    }
    usage();
    return 2;
}

#endif
