#ifndef PocketQwen4_Bridging_Header_h
#define PocketQwen4_Bridging_Header_h

#include <stdbool.h>

/// Streams decompression of a .bz2 file to a destination file using system libbz2 (<1 MB RAM).
/// Returns 0 on success, non-zero on error.
int pq_decompress_bz2_file(const char *src_path, const char *dst_path);

#endif
