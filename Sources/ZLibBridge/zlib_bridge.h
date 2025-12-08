#ifndef ZLIB_BRIDGE_H
#define ZLIB_BRIDGE_H

#include <stddef.h>

// Decompress gzip data
// Returns 0 on success, -1 on error
// Caller is responsible for freeing *decompressed
int decompress_gzip(const unsigned char *compressed, size_t compressed_size,
                    unsigned char **decompressed, size_t *decompressed_size);

// Compress data to gzip format
// Returns 0 on success, -1 on error
// Caller is responsible for freeing *compressed
int compress_gzip(const unsigned char *data, size_t data_size,
                  unsigned char **compressed, size_t *compressed_size);

#endif // ZLIB_BRIDGE_H

