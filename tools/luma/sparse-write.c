// SPDX-License-Identifier: GPL-2.0
// Writes standard input to a file and leaves holes where there are only zeros.
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static char buf[65536];

int main(int argc, char **argv)
{
	static const char zero[65536];
	off_t size = 0;
	int fd;

	if (argc != 2 || (fd = open(argv[1], O_WRONLY | O_CREAT | O_TRUNC, 0600)) < 0)
		return perror("open"), 1;
	for (;;) {
		size_t n = 0;
		while (n < sizeof(buf)) {
			ssize_t r = read(0, buf + n, sizeof(buf) - n);
			if (r < 0)
				return perror("read"), 1;
			if (!r)
				break;
			n += r;
		}
		if (!n)
			break;
		if (memcmp(buf, zero, n)) {
			for (size_t o = 0; o < n;) {
				ssize_t w = pwrite(fd, buf + o, n - o, size + o);
				if (w <= 0)
					return perror("write"), 1;
				o += w;
			}
		}
		size += n;
	}
	if (ftruncate(fd, size) || fsync(fd) || close(fd))
		return perror("close"), 1;
	printf("WROTE %lld\n", (long long)size);
	return 0;
}
