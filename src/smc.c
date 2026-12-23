// AppleSMC 讀寫實作：IOKit user client，selector 2。
#include "smc.h"
#include <IOKit/IOKitLib.h>
#include <libproc.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>

typedef struct { uint8_t major, minor, build, reserved; uint16_t release; } Vers;
typedef struct { uint16_t version, length; uint32_t cpu, gpu, mem; } PLimit;
typedef struct { uint32_t size, type; uint8_t attr; } KeyInfo;
typedef struct {
    uint32_t key; Vers vers; PLimit plimit; KeyInfo info;
    uint8_t result, status, data8; uint32_t data32; uint8_t bytes[32];
} Param;
_Static_assert(sizeof(Param) == 80, "SMC 結構大小必須是 80");

enum { CMD_READ = 5, CMD_WRITE = 6, CMD_INDEX = 8, CMD_INFO = 9 };
static io_connect_t conn;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static uint32_t last_error;
uint32_t smc_last_error(void) { return last_error; }

static uint32_t code(const char *s) {
    return (uint32_t)(uint8_t)s[0] << 24 | (uint32_t)(uint8_t)s[1] << 16 |
           (uint32_t)(uint8_t)s[2] << 8 | (uint8_t)s[3];
}
static bool call(Param *in, Param *out) {
    size_t n = sizeof *out;
    memset(out, 0, sizeof *out);
    pthread_mutex_lock(&lock);
    kern_return_t r = IOConnectCallStructMethod(conn, 2, in, sizeof *in, out, &n);
    pthread_mutex_unlock(&lock);
    if (r != KERN_SUCCESS) last_error = (uint32_t)r;
    else if (out->result) last_error = out->result;
    return r == KERN_SUCCESS && out->result == 0;
}
static bool info(const char *key, KeyInfo *ki) {
    if (strlen(key) != 4) return false;
    Param in = {0}, out;
    in.key = code(key); in.data8 = CMD_INFO;
    if (!call(&in, &out)) return false;
    *ki = out.info;
    return true;
}
bool smc_open(void) {
    if (conn) return true;
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!s) return false;
    kern_return_t r = IOServiceOpen(s, mach_task_self(), 0, &conn);
    IOObjectRelease(s);
    return r == KERN_SUCCESS;
}
bool smc_read(const char *key, double *v) {
    KeyInfo ki; Param in = {0}, out;
    if (!info(key, &ki)) return false;
    in.key = code(key); in.info.size = ki.size; in.data8 = CMD_READ;
    if (!call(&in, &out)) return false;
    const uint8_t *b = out.bytes;
    if (ki.type == code("flt ") && ki.size == 4) { float f; memcpy(&f, b, 4); *v = f; return true; }
    if (ki.type == code("ui8 ")) { *v = b[0]; return true; }
    if (ki.type == code("ui16")) { *v = b[0] << 8 | b[1]; return true; }
    if (ki.type == code("ui32")) { *v = (double)((uint32_t)b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]); return true; }
    return false;
}
bool smc_is_float(const char *key) { KeyInfo k; return info(key, &k) && k.type == code("flt ") && k.size == 4; }
int smc_key_count(void) { double v; return smc_read("#KEY", &v) ? (int)v : 0; }
bool smc_key_at(int index, char o[5]) {
    Param in = {0}, out;
    in.data8 = CMD_INDEX; in.data32 = (uint32_t)index;
    if (!call(&in, &out)) return false;
    o[0] = out.key >> 24; o[1] = out.key >> 16; o[2] = out.key >> 8; o[3] = out.key; o[4] = 0;
    return true;
}
static bool write_raw(const char *key, const char *type, const void *p, uint32_t n) {
    KeyInfo ki; Param in = {0}, out;
    if (!info(key, &ki) || ki.type != code(type) || ki.size != n) return false;
    in.key = code(key); in.info.size = n; in.data8 = CMD_WRITE;
    memcpy(in.bytes, p, n);
    return call(&in, &out);
}
bool smc_write_float(const char *key, float v) { return write_raw(key, "flt ", &v, 4); }
bool smc_write_u8(const char *key, uint8_t v) { return write_raw(key, "ui8 ", &v, 1); }

bool proc_running(const char *exe_path) {
    int cap = proc_listallpids(NULL, 0) + 64;
    pid_t *pids = calloc((size_t)cap, sizeof *pids);
    if (!pids) return false;
    int n = proc_listallpids(pids, cap * (int)sizeof *pids);
    bool hit = false;
    char path[PROC_PIDPATHINFO_MAXSIZE];
    for (int i = 0; i < n && !hit; i++) {
        int len = proc_pidpath(pids[i], path, sizeof path);
        hit = len > 0 && strcmp(path, exe_path) == 0;
    }
    free(pids);
    return hit;
}
