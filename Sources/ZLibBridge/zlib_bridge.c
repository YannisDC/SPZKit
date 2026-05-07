#include <zlib.h>
#include <stdlib.h>
#include <string.h>

int decompress_gzip(const unsigned char *compressed, size_t compressed_size, 
                    unsigned char **decompressed, size_t *decompressed_size) {
    z_stream stream = {0};
    
    // Initialize zlib with gzip header detection (16 | MAX_WBITS)
    if (inflateInit2(&stream, 16 + MAX_WBITS) != Z_OK) {
        return -1;
    }
    
    // Allocate output buffer
    size_t out_size = compressed_size * 4;  // Start with 4x input size
    unsigned char *out = (unsigned char *)malloc(out_size);
    if (!out) {
        inflateEnd(&stream);
        return -1;
    }
    
    stream.next_in = (Bytef *)compressed;
    stream.avail_in = (uInt)compressed_size;
    stream.next_out = out;
    stream.avail_out = (uInt)out_size;
    
    int ret = Z_OK;
    size_t total_out = 0;
    
    while (ret == Z_OK) {
        ret = inflate(&stream, Z_NO_FLUSH);
        
        if (ret == Z_OK && stream.avail_out == 0) {
            // Need more space
            size_t old_size = out_size;
            out_size *= 2;
            unsigned char *new_out = (unsigned char *)realloc(out, out_size);
            if (!new_out) {
                free(out);
                inflateEnd(&stream);
                return -1;
            }
            out = new_out;
            stream.next_out = out + old_size;
            stream.avail_out = (uInt)(out_size - old_size);
        }
    }
    
    if (ret == Z_STREAM_END) {
        total_out = stream.total_out;
        *decompressed = out;
        *decompressed_size = total_out;
        inflateEnd(&stream);
        return 0;
    } else {
        free(out);
        inflateEnd(&stream);
        return -1;
    }
}

int compress_gzip(const unsigned char *data, size_t data_size,
                  unsigned char **compressed, size_t *compressed_size) {
    z_stream stream = {0};
    
    // Initialize zlib with gzip format (16 + MAX_WBITS)
    if (deflateInit2(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, 
                     16 + MAX_WBITS, 9, Z_DEFAULT_STRATEGY) != Z_OK) {
        return -1;
    }
    
    // Allocate output buffer (start with input size, will grow if needed)
    size_t out_size = data_size + (data_size / 10) + 12;  // Add some overhead
    unsigned char *out = (unsigned char *)malloc(out_size);
    if (!out) {
        deflateEnd(&stream);
        return -1;
    }
    
    stream.next_in = (Bytef *)data;
    stream.avail_in = (uInt)data_size;
    stream.next_out = out;
    stream.avail_out = (uInt)out_size;
    
    int ret = deflate(&stream, Z_FINISH);
    
    if (ret == Z_STREAM_END) {
        *compressed = out;
        *compressed_size = stream.total_out;
        deflateEnd(&stream);
        return 0;
    } else {
        free(out);
        deflateEnd(&stream);
        return -1;
    }
}


