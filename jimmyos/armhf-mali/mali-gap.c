// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * JimmyOS: the library 32-bit programs load as libEGL.so.1,
 * libGLESv1_CM.so.1, libGLESv2.so.2 and libgbm.so.1 on the libmali GPU
 * setting (jimmyos-armhf-gpu bind-mounts it over those files).
 *
 * It holds no GL code. It needs libmali.so.1 (the unchanged 32-bit Mali
 * blob, found through its RUNPATH), so every EGL, GLES and GBM symbol a
 * program looks up, directly or with dlsym on this library, comes from
 * the blob.
 *
 * Its one job: the blob's LOAD segments are aligned for 64K pages. On
 * the Flip's 4K-page kernel the loader leaves the space between the
 * code segment and the data segment mapped but inaccessible, and the
 * blob's shader compiler reads into it (Hollow Knight and Shovel Knight
 * faulted at blob offset 0x25b8000, the first byte of that space, with
 * SEGV_ACCERR). Making that space readable gives the blob what a 64K
 * kernel would. Same fix as ROCKNIX's libmali hook patch "map the
 * loader gap left by 64K aligned LOAD segments" (sunshineinabox),
 * applied from a separate library so the blob itself stays unchanged.
 * MALI_NO_GAP_FIX=1 in the environment skips it.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <elf.h>
#include <errno.h>
#include <link.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

__attribute__((constructor)) static void
jimmyos_mali_gap(void)
{
	struct link_map *lm = NULL;
	const ElfW(Ehdr) *eh;
	const ElfW(Phdr) *ph;
	uintptr_t page = (uintptr_t)getpagesize();
	uintptr_t exec_end = 0, next = 0, guard;
	void *handle;
	int i;

	if (getenv("MALI_NO_GAP_FIX"))
		return;
	handle = dlopen("libmali.so.1", RTLD_NOW | RTLD_NOLOAD);
	if (!handle)
		return;
	if (dlinfo(handle, RTLD_DI_LINKMAP, &lm) || !lm || !lm->l_addr)
		goto out;
	eh = (const void *)lm->l_addr;
	if (memcmp(eh->e_ident, ELFMAG, SELFMAG))
		goto out;
	ph = (const void *)(lm->l_addr + eh->e_phoff);
	for (i = 0; i < eh->e_phnum; i++)
		if (ph[i].p_type == PT_LOAD && (ph[i].p_flags & PF_X) &&
		    ph[i].p_vaddr + ph[i].p_memsz > exec_end)
			exec_end = ph[i].p_vaddr + ph[i].p_memsz;
	guard = (exec_end + page - 1) & ~(page - 1);
	for (i = 0; i < eh->e_phnum; i++)
		if (ph[i].p_type == PT_LOAD && ph[i].p_vaddr >= guard &&
		    (!next || ph[i].p_vaddr < next))
			next = ph[i].p_vaddr;
	next &= ~(page - 1);
	if (exec_end && next > guard &&
	    mprotect((void *)(lm->l_addr + guard), next - guard, PROT_READ))
		fprintf(stderr, "jimmyos-mali: could not open the loader gap: %s\n",
			strerror(errno));
out:
	dlclose(handle);
}
