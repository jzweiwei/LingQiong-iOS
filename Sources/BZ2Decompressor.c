#include "PocketQwen4-Bridging-Header.h"
#include <bzlib.h>
#include <stdio.h>

int pq_decompress_bz2_file(const char *src_path, const char *dst_path) {
    if (!src_path || !dst_path) return -1;

    FILE *fin = fopen(src_path, "rb");
    if (!fin) return -2;

    FILE *fout = fopen(dst_path, "wb");
    if (!fout) {
        fclose(fin);
        return -3;
    }

    int bzerror = BZ_OK;
    BZFILE *bz = BZ2_bzReadOpen(&bzerror, fin, 0, 0, NULL, 0);
    if (bzerror != BZ_OK || !bz) {
        fclose(fout);
        fclose(fin);
        return -4;
    }

    unsigned char buf[65536];
    int status = 0;
    while (bzerror == BZ_OK) {
        int n = BZ2_bzRead(&bzerror, bz, buf, (int)sizeof(buf));
        if (bzerror == BZ_OK || bzerror == BZ_STREAM_END) {
            if (n > 0) {
                if (fwrite(buf, 1, (size_t)n, fout) != (size_t)n) {
                    status = -5;
                    break;
                }
            }
        } else {
            status = -6;
            break;
        }
    }

    int closeErr = BZ_OK;
    BZ2_bzReadClose(&closeErr, bz);
    fclose(fout);
    fclose(fin);
    return status;
}
