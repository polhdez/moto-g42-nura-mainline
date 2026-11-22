/* Bare arm64 "Image": PSCI SYSTEM_OFF as soon as we get control. */
	.section .text
	.globl _start
_start:
	b	entry			/* code0 */
	.long	0			/* code1 */
	.quad	0			/* text_offset */
	.quad	0x10000			/* image_size */
	.quad	0xa			/* flags: LE, 4K pages, anywhere */
	.quad	0, 0, 0			/* res2-4 */
	.ascii	"ARM\x64"		/* magic */
	.long	0			/* res5 */
entry:
	movz	w0, #0x0008
	movk	w0, #0x8400, lsl #16	/* PSCI_SYSTEM_OFF = 0x84000008 */
	smc	#0
	movz	w0, #0x0008
	movk	w0, #0x8400, lsl #16
	hvc	#0
1:	wfi
	b	1b
	.balign	0x10000
