/* Give Clang 23's AMDGPU builtins the vector types that they declare.
 *
 * Radiance 2.13.0 passes __fp16, __bf16, and some float vectors to the six builtins below, which
 * declare _Float16 and short vectors.  Upstream LLVM's Clang 23 no longer converts between vector
 * types of equal size there, and stops.  Each macro bit-casts the operands and calls the builtin of
 * the same name.  The ebuild includes this file in every HIP unit with -include.
 *
 * A HIP unit is compiled for the card and for the host, and both passes type-check the device code,
 * so this acts for both.  With these macros, the kernels of gfx1100-1103, gfx1150-1152, gfx1200, and
 * gfx1201 build.  None of them has run on a card.  gfx908 uses other builtins, not covered here.
 */
#pragma once
#if defined(__HIP__) && defined(__clang_major__) && __clang_major__ == 23
typedef _Float16 gentoo_h2  __attribute__((ext_vector_type(2)));
typedef _Float16 gentoo_h8  __attribute__((ext_vector_type(8)));
typedef _Float16 gentoo_h16 __attribute__((ext_vector_type(16)));
typedef short    gentoo_s2  __attribute__((ext_vector_type(2)));
typedef short    gentoo_s8  __attribute__((ext_vector_type(8)));
typedef short    gentoo_s16 __attribute__((ext_vector_type(16)));
#define GENTOO_CAST(T, x) __builtin_bit_cast(T, x)
#define __builtin_amdgcn_fdot2(a, b, c, k) \
	__builtin_amdgcn_fdot2(GENTOO_CAST(gentoo_h2, a), GENTOO_CAST(gentoo_h2, b), c, k)
#define __builtin_amdgcn_fdot2_f32_bf16(a, b, c, k) \
	__builtin_amdgcn_fdot2_f32_bf16(GENTOO_CAST(gentoo_s2, a), GENTOO_CAST(gentoo_s2, b), c, k)
#define __builtin_amdgcn_wmma_f32_16x16x16_bf16_w32(a, b, c) \
	__builtin_amdgcn_wmma_f32_16x16x16_bf16_w32(GENTOO_CAST(gentoo_s16, a), GENTOO_CAST(gentoo_s16, b), c)
#define __builtin_amdgcn_wmma_f32_16x16x16_f16_w32(a, b, c) \
	__builtin_amdgcn_wmma_f32_16x16x16_f16_w32(GENTOO_CAST(gentoo_h16, a), GENTOO_CAST(gentoo_h16, b), c)
#define __builtin_amdgcn_wmma_f32_16x16x16_bf16_w32_gfx12(a, b, c) \
	__builtin_amdgcn_wmma_f32_16x16x16_bf16_w32_gfx12(GENTOO_CAST(gentoo_s8, a), GENTOO_CAST(gentoo_s8, b), c)
#define __builtin_amdgcn_wmma_f32_16x16x16_f16_w32_gfx12(a, b, c) \
	__builtin_amdgcn_wmma_f32_16x16x16_f16_w32_gfx12(GENTOO_CAST(gentoo_h8, a), GENTOO_CAST(gentoo_h8, b), c)
#endif
