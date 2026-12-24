# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

PYTHON_COMPAT=( python3_{12..15} )
# AMDGPU_TARGETS is limited to the targets in AMDGPU_FLAGS below.
ROCM_SKIP_GLOBALS=1

inherit check-reqs cmake flag-o-matic multiprocessing python-any-r1 rocm systemd
inherit tmpfiles toolchain-funcs

DESCRIPTION="Inference server for language, image, audio, and video models on AMD GPUs"
HOMEPAGE="https://git.radiance.stilldeadco.de/radiance/radiance-ro"
# A one-time read-only copy of upstream's Codeberg repository, which is gone.
SRC_URI="https://git.radiance.stilldeadco.de/radiance/radiance-ro/archive/v${PV}.tar.gz -> ${P}.tar.gz"
S="${WORKDIR}/${PN}-ro"

# Radiance is Apache-2.0.  The server binary also holds:
#   MIT, BSD-2: the libraries in vendor/, and ported code and tables
#   ISC, OFL-1.1: the dashboard's icons and fonts
#   Unicode-3.0: character tables
#   Fastino-Community: with USE=glide, a rewrite of GLiDE's prompt code
#   LFM-1.0: with USE=liquid-d1, prompt text for Liquid AI's d1 models
LICENSE="
	Apache-2.0 BSD-2 ISC MIT OFL-1.1 Unicode-3.0
	glide? ( Fastino-Community )
	liquid-d1? ( LFM-1.0 )
"
SLOT="0"
KEYWORDS="~amd64"

# Upstream has kernels for more cards.  Clang 23 has built the kernels of
# these; add a target here once it has built.  On by default: those that
# rocm.eclass also lists as official for ROCm 7.
AMDGPU_DEFAULT_ON=( gfx1100 gfx1101 gfx1200 gfx1201 )
AMDGPU_DEFAULT_OFF=( gfx1102 gfx1103 gfx1150 gfx1151 gfx1152 )
AMDGPU_FLAGS=(
	"${AMDGPU_DEFAULT_ON[@]/#/amdgpu_targets_}"
	"${AMDGPU_DEFAULT_OFF[@]/#/amdgpu_targets_}"
)

IUSE="
	${AMDGPU_DEFAULT_ON[*]/#/+amdgpu_targets_}
	${AMDGPU_DEFAULT_OFF[*]/#/amdgpu_targets_}
	default-offline +ffmpeg glide kbench liquid-d1 selinux test
"
REQUIRED_USE="|| ( ${AMDGPU_FLAGS[*]} )"
# Only src_test reads it: two upstream test cases fail without AVX2.
IUSE+=" cpu_flags_x86_avx2"
# bindist: some files follow ComfyUI (GPL-3) closely, and whether any is a
# derivative work is an open question.  FFmpeg built with USE=gpl is under
# the GPL as well.
RESTRICT="bindist !test? ( test )"

# The media code uses AVChannelLayout, which came with FFmpeg 5.1.
COMMON_DEPEND="
	dev-libs/openssl:=
	dev-libs/rocr-runtime:=
	>=dev-util/hip-7.2:=
	sci-libs/openblas
	ffmpeg? ( >=media-video/ffmpeg-5.1:= )
"
DEPEND="
	${COMMON_DEPEND}
	virtual/os-headers
"
# curl and jq: hfget.sh, which downloads models
RDEPEND="
	${COMMON_DEPEND}
	acct-group/radiance
	acct-user/radiance
	app-misc/jq
	net-misc/curl
	virtual/tmpfiles
	selinux? ( >=sec-policy/selinux-radiance-2.20260922_p1 )
"
BDEPEND="
	ffmpeg? ( virtual/pkgconfig )
	test? (
		${PYTHON_DEPS}
		app-misc/jq
	)
"

PATCHES=(
	"${FILESDIR}"/${PN}-2.13.0-loopback-default.patch
	"${FILESDIR}"/${PN}-2.13.0-offline.patch
	"${FILESDIR}"/${PN}-2.13.0-license-flags.patch
)

_radiance_check_reqs() {
	[[ ${MERGE_TYPE} == binary ]] && return
	tc-check-openmp
	# Upstream's Dockerfile gives 2 to 3 GB for one device unit.
	local CHECKREQS_MEMORY=$(( $(get_makeopts_jobs) * 3 ))G
	check-reqs_${EBUILD_PHASE_FUNC}
}

pkg_pretend() {
	_radiance_check_reqs
}

pkg_setup() {
	_radiance_check_reqs
	use test && python-any-r1_pkg_setup
}

src_prepare() {
	cmake_src_prepare

	# device_test has passed in 93 to 158 seconds on the test host, and has
	# also hit upstream's limit of 120.  600 is what upstream allows
	# sanitizer and Debug builds.
	sed -i 's/^set(RAD_TEST_TIMEOUT 120)$/set(RAD_TEST_TIMEOUT 600)/' \
		tests/CMakeLists.txt || die
}

src_configure() {
	# The same inline functions are built once per CPU level and chosen at run
	# time; LTO could keep the AVX2 copy for every CPU.
	filter-lto
	# cmake.eclass clears CMake's per-type flags, and -DNDEBUG with them.
	append-cppflags -DNDEBUG
	local -x HIPFLAGS="${HIPFLAGS} -include ${FILESDIR}/${PN}-clang23-builtins.h"

	local archs=$(get_amdgpu_flags)
	local mycmakeargs=(
		# Without both lists CMake asks the build host's cards.
		-DRAD_GPU_TARGETS="${archs%;}"
		-DCMAKE_HIP_ARCHITECTURES="${archs%;}"
		-DCMAKE_HIP_COMPILER="$(tc-getHIPCXX)"
		-DRAD_WITH_HIP=ON
		-DRAD_HIP_RPATH=OFF
		-DRAD_WITH_FFMPEG=$(usex ffmpeg ON OFF)
		-DRAD_WITH_GLIDE=$(usex glide ON OFF)
		-DRAD_WITH_LIQUID_D1=$(usex liquid-d1 ON OFF)
		-DRAD_BUILD_TESTS=$(usex test)
		# The plugins are ELF files, so they do not belong in /usr/share.
		-DCMAKE_INSTALL_DATADIR="$(get_libdir)"
	)
	cmake_src_configure
}

src_test() {
	# The unit tests fail past 10 s of CPU time each; allow slower CPUs more.
	local -x RAD_TEST_CPU_BUDGET_SCALE=10
	local CMAKE_SKIP_TESTS=(
		# Run below instead, for gfx1201 only: ctest gives it one job per core,
		# up to 24
		'^chain_scalar_audit$'
	)
	# Cases to leave out of upstream's test programs, as "-name"
	local skip=()
	if ! use cpu_flags_x86_avx2; then
		# AVX adds a matrix product in another order above 8 rows, so chunked
		# and whole embeddings round further apart than the case allows.
		skip+=( -qwen3_embedding_ffn_chunks_match_the_whole_step )
		# Counts instructions, and glibc's memcmp takes too many on such a CPU
		skip+=( -a_drain_that_almost_matches_long_stop_strings_costs_a_bounded_amount )
	fi
	if [[ $(stat -f -c %T "${BUILD_DIR}") == zfs ]]; then
		# On ZFS, MADV_WILLNEED reads nothing into the page cache.
		skip+=(
			-a_host_gather_from_the_mapped_tier_reads_its_rows_ahead_of_its_kernel
			-a_long_host_gather_reads_its_rows_ahead_beside_its_kernel_when_they_are_resident
		)
		# ZFS wants 128 KiB direct reads, more than the test's file has room for.
		# The program has no option to leave out that one case.
		CMAKE_SKIP_TESTS+=( '^avx_check$' )
	fi
	if ! use ffmpeg; then
		# Each of these makes or reads a picture or a video before it
		# reaches what it checks, and without FFmpeg that fails.
		skip+=(
			-a_prompt_past_the_models_token_limit_is_cut_before_the_length_check
			-multi_window_progress_stays_monotonic_and_finishes_valid_mp4
			-a_subject_mask_is_what_u2net_computes
			-a_subject_mask_is_what_isnet_computes
		)
	fi
	local -x RAD_TEST_FILTER="${skip[*]}"
	# gpu needs a card, oot rebuilds every plugin, upstream expects parity to
	# fail while libhalo lacks some of libr4d's operations, and perf asserts
	# wall-clock times.
	cmake_src_test -LE 'gpu|oot|parity|perf'
	# The audit compiles for gfx1201 whatever the build's targets are, but with
	# the build's flags.  Without that card among them it finds almost no
	# kernel, and its result says nothing.
	if use amdgpu_targets_gfx1201; then
		J=$(get_makeopts_jobs) "${EPYTHON}" "${S}"/tests/chain_scalar_audit.py \
			"${BUILD_DIR}" "${BUILD_DIR}"/chain_scalar_audit --check || die
	fi
}

src_install() {
	cmake_src_install

	local home=/usr/$(get_libdir)/radiance
	# Needs PyTorch and peft; ::gentoo has no peft.
	rm "${ED}"/usr/bin/rad-export || die
	if ! use kbench; then
		rm "${ED}"/usr/bin/{rad-kbench,*_selftest} || die
		rm -r "${ED}${home}"/{fixtures,kernels.rkb,kernels_moe.rkb} || die
	elif ! use liquid-d1; then
		rm "${ED}${home}"/fixtures/d1-3b-text_kv{bf16,i8}.rkb || die
	fi

	# rad-convert's inputs, which upstream's install rules leave out
	insinto /usr/share/radiance/data
	doins -r data/{codebooks,recipes,vhead}
	# Files the flint, cohere, and nemochonk recipes name
	doins data/{flint-zero-bias.safetensors,cohereasrv2-chat-template.jinja}
	insinto /usr/share/radiance/deploy
	doins -r deploy/chat-templates
	if ! use liquid-d1; then
		rm "${ED}"/usr/share/radiance/data/recipes/d1-3b-iq8r.recipe || die
	fi

	# rad-tune writes its results beside the plugins, where the server looks.
	dosym -r /var/lib/radiance/tune ${home}/tune

	cp "${FILESDIR}"/radiance.service "${T}"/ || die
	if use default-offline; then
		sed -i 's/^Environment=RADIANCE_OFFLINE=$/&1/' "${T}"/radiance.service || die
	fi
	systemd_dounit "${T}"/radiance.service
	newtmpfiles "${FILESDIR}"/radiance.tmpfiles radiance.conf
	insinto /etc/radiance
	# The configuration may hold an API key; pkg_preinst lets the server read it.
	insopts -m0640
	doins "${FILESDIR}"/radiance.yaml
	insopts -m0600
	doins "${FILESDIR}"/radiance.env

	docinto examples
	dodoc "${FILESDIR}"/dropins/*.conf
	docompress -x /usr/share/doc/${PF}/examples
	docinto .
	dodoc README.md docs/*.md
	newdoc "${FILESDIR}"/radiance-gentoo.md README.gentoo.md
	# Upstream installs the other bundled licenses here, but not these three:
	# rapidyaml, and debugbreak and fast_float, which ryml.hpp embeds.
	sed -n '/Copyright (c) 2011-2021, Scott Tsai/,/\*\//p' vendor/rapidyaml/ryml.hpp \
		> "${T}"/debugbreak.LICENSE || die
	[[ -s ${T}/debugbreak.LICENSE ]] || die "no debugbreak license in ryml.hpp"
	sed -n '/^\/\/ MIT License Notice/,/DEALINGS IN THE SOFTWARE/p' vendor/rapidyaml/ryml.hpp \
		| sed 's|^// \{0,1\}||' > "${T}"/fast_float.LICENSE || die
	[[ -s ${T}/fast_float.LICENSE ]] || die "no fast_float license in ryml.hpp"
	docinto third_party
	newdoc vendor/rapidyaml/LICENSE.txt rapidyaml.LICENSE
	dodoc "${T}"/{debugbreak,fast_float}.LICENSE
}

pkg_preinst() {
	# Not in src_install, which has no need of the account.
	fowners root:radiance /etc/radiance/radiance.yaml
}

pkg_postinst() {
	tmpfiles_process radiance.conf

	elog "To serve a model, name it in ${EROOT}/etc/radiance/radiance.yaml, check"
	elog "the file, and start the service:"
	elog
	elog "  radiance --config /etc/radiance/radiance.yaml --check"
	elog "  systemctl enable --now radiance.service"
	elog
	elog "radiance.service does not start before the file names a model.  It listens"
	elog "on 127.0.0.1:8000 unless the file says otherwise."
	elog
	elog "See ${EPREFIX}/usr/share/doc/${PF}/README.gentoo.md"
}
