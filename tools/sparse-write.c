// SPDX-License-Identifier: GPL-2.0
// Runs on the tablet, for send-image.py.
//   sparse-write put CHUNK FILE OFFSET   write a piece, leave holes for zeros, read it back
//   sparse-write sum FILE OFFSET LENGTH  only read it
//   sparse-write size FILE LENGTH        set the length
// Prints "SUM <sha256 of what is on the storage>", or "ERROR ...".
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define BLOCK 4096

static const uint32_t K[64] = {
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
};
static uint32_t H[8] = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
			 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 };

static uint32_t ror(uint32_t x, int n) { return x >> n | x << (32 - n); }

static void sha_block(const uint8_t *p)
{
	uint32_t w[64], v[8];

	for (int i = 0; i < 16; i++, p += 4)
		w[i] = (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3];
	for (int i = 16; i < 64; i++)
		w[i] = w[i - 16] + w[i - 7] +
		       (ror(w[i - 15], 7) ^ ror(w[i - 15], 18) ^ w[i - 15] >> 3) +
		       (ror(w[i - 2], 17) ^ ror(w[i - 2], 19) ^ w[i - 2] >> 10);
	memcpy(v, H, sizeof(v));
	for (int i = 0; i < 64; i++) {
		uint32_t a = v[7] + (ror(v[4], 6) ^ ror(v[4], 11) ^ ror(v[4], 25)) +
			     ((v[4] & v[5]) ^ (~v[4] & v[6])) + K[i] + w[i];
		uint32_t b = (ror(v[0], 2) ^ ror(v[0], 13) ^ ror(v[0], 22)) +
			     ((v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2]));
		memmove(v + 1, v, 28);
		v[4] += a;
		v[0] = a + b;
	}
	for (int i = 0; i < 8; i++)
		H[i] += v[i];
}

static int fail(const char *what)
{
	printf("ERROR %s: %s\n", what, errno ? strerror(errno) : "too short");
	return 1;
}

// Reads n bytes, or less at the end of the file
static ssize_t get(int fd, uint8_t *buf, size_t n, off_t at)
{
	size_t done = 0;

	while (done < n) {
		ssize_t r = pread(fd, buf + done, n - done, at + done);
		if (r < 0)
			return -1;
		if (!r)
			break;
		done += r;
	}
	return done;
}

static int sum(int fd, off_t at, off_t len)
{
	static uint8_t buf[1 << 20], end[128];
	off_t left = len;

	// From the storage, not from the memory
	posix_fadvise(fd, at, len, POSIX_FADV_DONTNEED);
	while (left) {
		size_t n = left < (off_t)sizeof(buf) ? left : sizeof(buf), full = n / 64 * 64;
		errno = 0;
		if (get(fd, buf, n, at) != (ssize_t)n)
			return fail("read back");
		for (size_t i = 0; i < full; i += 64)
			sha_block(buf + i);
		at += n;
		left -= n;
		if (!left) {
			memcpy(end, buf + full, n - full);
		}
	}
	size_t rest = len % 64, all = rest < 56 ? 64 : 128;
	end[rest] = 0x80;
	for (int i = 0; i < 8; i++)
		end[all - 1 - i] = (uint64_t)len * 8 >> 8 * i;
	for (size_t i = 0; i < all; i += 64)
		sha_block(end + i);
	printf("SUM ");
	for (int i = 0; i < 8; i++)
		printf("%08x", H[i]);
	printf("\n");
	return 0;
}

int main(int argc, char **argv)
{
	static const uint8_t zero[BLOCK];
	static uint8_t buf[BLOCK], old[BLOCK];

	if (argc == 5 && !strcmp(argv[1], "sum")) {
		int fd = open(argv[2], O_RDONLY | O_LARGEFILE);
		return fd < 0 ? fail("open") : sum(fd, atoll(argv[3]), atoll(argv[4]));
	}
	if (argc == 4 && !strcmp(argv[1], "size")) {
		int fd = open(argv[2], O_WRONLY | O_LARGEFILE);
		if (fd < 0 || ftruncate(fd, atoll(argv[3])) || fsync(fd))
			return fail("size");
		return puts("OK"), 0;
	}
	if (argc != 5 || strcmp(argv[1], "put"))
		return puts("ERROR usage"), 1;

	int in = open(argv[2], O_RDONLY), fd = open(argv[3], O_RDWR | O_CREAT | O_LARGEFILE, 0600);
	off_t at = atoll(argv[4]), pos = 0, size;
	ssize_t n;

	if (in < 0 || fd < 0)
		return fail("open");
	size = lseek(fd, 0, SEEK_END);
	while ((n = get(in, buf, BLOCK, pos)) > 0) {
		int skip = 0;
		if (!memcmp(buf, zero, n)) {
			ssize_t o = at + pos < size ? get(fd, old, n, at + pos) : 0;
			skip = o <= 0 || !memcmp(old, zero, o);
		}
		if (!skip && pwrite(fd, buf, n, at + pos) != n)
			return fail("write");
		pos += n;
	}
	if (n < 0)
		return fail("chunk");
	if (at + pos > size && ftruncate(fd, at + pos))
		return fail("size");
	if (fsync(fd))
		return fail("fsync");
	return sum(fd, at, pos);
}
