#ifndef NATIVE_READER_H
#define NATIVE_READER_H
#include <sqlite3.h>
#include <stdint.h>
#include <stddef.h>
int sy_inflate(const uint8_t *input, size_t ilen, uint8_t *output, size_t olen);
uint32_t sy_crc(const uint8_t *bytes, size_t length);
void sy_hash(const uint8_t *bytes, size_t length, uint8_t *digest);
size_t sy_gb18030(const uint8_t *bytes, size_t length, uint8_t *out, size_t capacity);
int sy_bind(sqlite3_stmt *statement, const char *key, const void *bytes, int count);
#endif
