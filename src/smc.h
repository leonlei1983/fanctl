// AppleSMC 讀寫（非公開介面）。讀取不需要權限，寫入需要 root。
#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>
bool smc_open(void);
uint32_t smc_last_error(void);                        // 最近一次失敗：核心錯誤碼或 SMC 結果碼
int smc_key_count(void);
bool smc_key_at(int index, char out[5]);
bool smc_read(const char *key, double *out);          // 只支援 flt / ui8 / ui16 / ui32
bool smc_is_float(const char *key);
bool smc_write_float(const char *key, float v);
bool smc_write_u8(const char *key, uint8_t v);
bool proc_running(const char *exe_path);              // 有沒有這個完整路徑的程序
