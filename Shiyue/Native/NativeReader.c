#include "include/NativeReader.h"
#include <zlib.h>
#include <iconv.h>
#include <limits.h>
#ifdef __APPLE__
#include <CommonCrypto/CommonDigest.h>
#else
#include <openssl/sha.h>
#endif

int sy_inflate(const uint8_t *input, size_t ilen, uint8_t *output, size_t olen) {
    if (!input || !output || ilen > UINT_MAX || olen > UINT_MAX) return 0;
    z_stream z = {0};
    z.next_in = (Bytef *)input;
    z.avail_in = (uInt)ilen;
    z.next_out = (Bytef *)output;
    z.avail_out = (uInt)olen;
    if (inflateInit2(&z, -MAX_WBITS) != Z_OK) return 0;
    int ok = inflate(&z, Z_FINISH) == Z_STREAM_END && z.total_out == olen && z.total_in == ilen;
    inflateEnd(&z);
    return ok;
}
uint32_t sy_crc(const uint8_t *bytes, size_t length) {
    return (uint32_t)crc32(0, bytes, (uInt)length);
}
void sy_hash(const uint8_t *bytes, size_t length, uint8_t *digest) {
#ifdef __APPLE__
    CC_SHA256(bytes, (CC_LONG)length, digest);
#else
    SHA256(bytes, length, digest);
#endif
}
size_t sy_gb18030(const uint8_t *bytes, size_t length, uint8_t *out, size_t capacity) {
    iconv_t c = iconv_open("UTF-8", "GB18030");
    if (c == (iconv_t)-1) return 0;
    char *from = (char *)bytes;
    char *to = (char *)out;
    size_t left = capacity;
    size_t status = iconv(c, &from, &length, &to, &left);
    iconv_close(c);
    return status == (size_t)-1 || length ? 0 : capacity - left;
}
int sy_bind(sqlite3_stmt *statement, const char *key, const void *bytes, int count) {
    int status = sqlite3_bind_text(statement, 1, key, -1, SQLITE_TRANSIENT);
    if (status == SQLITE_OK && bytes)
        status = sqlite3_bind_blob(statement, 2, bytes, count, SQLITE_TRANSIENT);
    return status;
}
