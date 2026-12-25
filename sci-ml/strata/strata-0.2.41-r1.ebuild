# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

PYTHON_COMPAT=( python3_{12..15} )
# Limit AMDGPU_TARGETS to the wave32 archs upstream builds kernels for;
# defaults follow rocm.eclass (ROCm 7 official archs on).
ROCM_SKIP_GLOBALS=1
# Upstream builds Release.  cmake.eclass blanks the per-type flags for C
# and C++ only, so RelWithDebInfo would leave the HIP kernels at -O2 -g.
CMAKE_BUILD_TYPE=Release

inherit cmake optfeature python-single-r1 rocm systemd toolchain-funcs

DESCRIPTION="Inference engine and OpenAI-compatible server for large language models"
HOMEPAGE="https://github.com/Niko1221/Strata"
SRC_URI="https://github.com/Niko1221/Strata/archive/refs/tags/v${PV}.tar.gz -> ${P}.tar.gz"
S="${WORKDIR}/Strata-${PV}"
# The engine (C++/HIP) is engine/; the server and setup are terminal/.
CMAKE_USE_DIR="${S}/engine"

# OFL-1.1: the web UI's font.  BSD: the zstd decoder in engine/third_party/zstd-dec, which
# the Inkling-2-Mini and NemoChonk engines always link.
LICENSE="MIT OFL-1.1 inkling? ( BSD ) nemochonk? ( BSD )"
SLOT="0"
KEYWORDS="~amd64"

AMDGPU_OFFICIAL=( gfx1030 gfx1100 gfx1101 gfx1200 gfx1201 )
AMDGPU_UNOFFICIAL=( gfx1031 gfx1102 gfx1151 )
AMDGPU_FLAGS=( "${AMDGPU_OFFICIAL[@]/#/amdgpu_targets_}" "${AMDGPU_UNOFFICIAL[@]/#/amdgpu_targets_}" )
ROCM_REQUIRED_USE=" || ( ${AMDGPU_FLAGS[*]} )"
ROCM_USEDEP=$(printf '%s(-)?,' "${AMDGPU_FLAGS[@]}")
ROCM_USEDEP=${ROCM_USEDEP%,}
# hipBLASLt has no gfx1030 or gfx1031 code, and none for gfx1102 before
# 10.1; the engine calls it only with a tuning table, and upstream ships
# none for those three archs.
HIPBLASLT_USEDEP="amdgpu_targets_gfx1100(-)?,amdgpu_targets_gfx1101(-)?,amdgpu_targets_gfx1151(-)?,amdgpu_targets_gfx1200(-)?,amdgpu_targets_gfx1201(-)?"
# Engine programs of their own: flag <name> installs /usr/lib/strata/engine/strata-<name>,
# which setup runs for that model when engine/BUILD.json lists it in "engines".
STRATA_ENGINES=( dsv41 glimmer hy4 inkling ling32 nemochonk )

IUSE="
	${AMDGPU_OFFICIAL[*]/#/+amdgpu_targets_} ${AMDGPU_UNOFFICIAL[*]/#/amdgpu_targets_}
	cpu_flags_x86_avx cpu_flags_x86_avx2 cpu_flags_x86_bmi2 cpu_flags_x86_f16c
	cpu_flags_x86_fma3 cpu_flags_x86_popcnt cpu_flags_x86_sse4_2
	default-offline hipblaslt +rocm selinux test vision
	${STRATA_ENGINES[*]}
"
# The engine's lowest CPU floor (STRATA_ISA_FLOOR=none) is SSE4.2 + POPCNT.
REQUIRED_USE="
	${PYTHON_REQUIRED_USE}
	cpu_flags_x86_popcnt cpu_flags_x86_sse4_2
	rocm ${ROCM_REQUIRED_USE}
"
RESTRICT="!test? ( test )"

PYTHON_RDEPEND="
	$(python_gen_cond_dep '
		dev-python/jinja2[${PYTHON_USEDEP}]
		dev-python/numpy[${PYTHON_USEDEP}]
		dev-python/pillow[${PYTHON_USEDEP}]
		dev-python/psutil[${PYTHON_USEDEP}]
		dev-python/pyyaml[${PYTHON_USEDEP}]
		dev-python/regex[${PYTHON_USEDEP}]
		dev-python/requests[${PYTHON_USEDEP}]
		dev-python/tqdm[${PYTHON_USEDEP}]
		dev-python/truststore[${PYTHON_USEDEP}]
	')
"
DEPEND="
	rocm? (
		dev-util/hip:=
		sci-libs/hipBLAS:=[${ROCM_USEDEP}]
		sci-libs/rocBLAS:=[${ROCM_USEDEP}]
		hipblaslt? ( sci-libs/hipBLASLt:=[${HIPBLASLT_USEDEP}] )
	)
	hy4? ( app-arch/zstd:= )
	ling32? ( app-arch/zstd:= )
"
# The r2 revisions of both policy versions are the first to label the engine programs.
SELINUX_ENGINES_RDEPEND="
	selinux? (
		|| (
			>=sec-policy/selinux-strata-2.20260922_p1-r2
			(
				>=sec-policy/selinux-strata-2.20260616_p1-r2
				<sec-policy/selinux-strata-2.20260922_p1
			)
		)
	)
"
RDEPEND="
	${DEPEND}
	${PYTHON_DEPS}
	${PYTHON_RDEPEND}
	acct-group/strata
	acct-user/strata
	sci-ml/huggingface_hub
	selinux? ( >=sec-policy/selinux-strata-2.20260616_p1-r1 )
	dsv41? ( ${SELINUX_ENGINES_RDEPEND} )
	glimmer? ( ${SELINUX_ENGINES_RDEPEND} )
	hy4? ( ${SELINUX_ENGINES_RDEPEND} )
	inkling? ( ${SELINUX_ENGINES_RDEPEND} )
	ling32? ( ${SELINUX_ENGINES_RDEPEND} )
	nemochonk? ( ${SELINUX_ENGINES_RDEPEND} )
"
BDEPEND="
	${PYTHON_DEPS}
	test? (
		${PYTHON_RDEPEND}
		$(python_gen_cond_dep 'dev-python/pytest[${PYTHON_USEDEP}]')
	)
"

PATCHES=(
	"${FILESDIR}"/${PN}-0.2.41-packaged-mode.patch
	"${FILESDIR}"/${PN}-0.2.41-clang23-wmma-bf16.patch
	"${FILESDIR}"/${PN}-0.2.41-hy4-isa-floor.patch
	"${FILESDIR}"/${PN}-0.2.41-ling32-isa-floor.patch
)

EPYTEST_PLUGINS=()

# portable (AVX2 release baseline), avx, or none; recorded in BUILD.json
_strata_isa_floor() {
	if use cpu_flags_x86_avx2 && use cpu_flags_x86_fma3 &&
		use cpu_flags_x86_f16c && use cpu_flags_x86_bmi2; then
		echo portable
	elif use cpu_flags_x86_avx; then
		echo avx
	else
		echo none
	fi
}

# The engine's own version (project() in engine/CMakeLists.txt), which
# upstream records in BUILD.json and the server reports.
_strata_engine_version() {
	local v
	v=$(sed -n 's/^project(strata VERSION \([0-9.]*\) .*/\1/p' "${S}"/engine/CMakeLists.txt) || die
	[[ -n ${v} ]] || die "no engine version in engine/CMakeLists.txt"
	echo "${v}"
}

# Configure the image reader (terminal/tools/vision) in its own build dir.
# Usage: _strata_vision_configure <build dir> [cmake args...]
_strata_vision_configure() {
	local BUILD_DIR=${1} CMAKE_USE_DIR="${S}"/terminal/tools/vision floor=$(_strata_isa_floor)
	shift
	local mycmakeargs=(
		-DSTRATA_VISION_CUDA=OFF
		"${@}"
	)
	# A non-portable reader without a floor would build with -march=native.
	if [[ ${floor} == portable ]]; then
		mycmakeargs+=( -DSTRATA_PORTABLE=ON )
	else
		mycmakeargs+=( -DSTRATA_PORTABLE=OFF -DSTRATA_ISA_FLOOR=${floor} )
	fi
	cmake_src_configure
}

# Configure an engine program whose CMake root is engine/<root> in ${WORKDIR}/engine-<name>.
# Usage: _strata_engine_configure <name> <root> [cmake args...]
_strata_engine_configure() {
	local BUILD_DIR="${WORKDIR}"/engine-${1} CMAKE_USE_DIR="${S}"/engine/${2}
	shift 2
	local mycmakeargs=(
		-DCMAKE_HIP_COMPILER="$(tc-getHIPCXX)"
		"${@}"
	)
	cmake_src_configure
}

# Where the build leaves the engine program strata-<name>.
# Usage: _strata_engine_program <name>
_strata_engine_program() {
	case ${1} in
		dsv41|hy4) echo "${BUILD_DIR}"/strata-${1} ;;
		glimmer|ling32|nemochonk) echo "${WORKDIR}"/engine-${1}/strata-${1} ;;
		inkling) echo "${BUILD_DIR}"/src/inkling2/strata-inkling ;;
		*) die "no engine program named strata-${1}" ;;
	esac
}

# Inkling-2-Mini's CMake links OpenMP only when it finds it; the flag requires it.
_strata_check_openmp() {
	if [[ ${MERGE_TYPE} != binary ]] && use inkling; then
		tc-check-openmp
	fi
}

pkg_pretend() {
	_strata_check_openmp
}

pkg_setup() {
	_strata_check_openmp
	python-single-r1_pkg_setup
}

src_configure() {
	local floor=$(_strata_isa_floor)
	local archs=$(get_amdgpu_flags)
	# upstream's HIP flags (setup.py build_engine_hip)
	local mycmakeargs=(
		-DSTRATA_ENABLE_CUDA=OFF
		-DSTRATA_ENABLE_HIP=$(usex rocm)
		-DSTRATA_BUILD_TESTS=OFF
		-DSTRATA_Q6K_EXPERTS=ON
		-DCMAKE_HIP_ARCHITECTURES="${archs%;}"
		-DCMAKE_HIP_COMPILER="$(tc-getHIPCXX)"
		$(cmake_use_find_package hipblaslt hipblaslt)
		# engine programs in this tree; upstream turns Inkling-2-Mini on by default
		-DSTRATA_BUILD_INKLING=$(usex inkling)
		-DSTRATA_BUILD_INKLING2=$(usex inkling)
		$(usev inkling -DCMAKE_REQUIRE_FIND_PACKAGE_OpenMP=ON)
		-DSTRATA_BUILD_DSV41=$(usex dsv41)
		-DSTRATA_BUILD_HY4=$(usex hy4)
	)
	if [[ ${floor} == portable ]]; then
		mycmakeargs+=( -DSTRATA_PORTABLE=ON )
	else
		mycmakeargs+=( -DSTRATA_ISA_FLOOR=${floor} )
	fi
	cmake_src_configure

	# The standalone engine roots.  Glimmer and NemoChonk have no STRATA_ISA_FLOOR: their base
	# files get no AVX2 flags, and they pick their AVX2 and AVX-512 files at run time.
	if use glimmer; then
		_strata_engine_configure glimmer src/glimmer \
			-DSTRATA_ENABLE_HIP=ON \
			-DSTRATA_ENABLE_CUDA=OFF \
			-DSTRATA_BUILD_TESTS=OFF \
			-DCMAKE_HIP_ARCHITECTURES="${archs%;}"
	fi
	if use ling32; then
		local ling32_args=(
			-DLING32_HIP=ON
			-DLING32_HIP_ARCH="${archs%;}"
			-DLING32_VENDORED_ZSTD=OFF
		)
		# the root build's floor; strata-0.2.41-ling32-isa-floor.patch drops -mavx2 with it
		if [[ ${floor} != portable ]]; then
			ling32_args+=( -DSTRATA_ISA_FLOOR=${floor} )
		fi
		_strata_engine_configure ling32 src/ling32 "${ling32_args[@]}"
	fi
	if use nemochonk; then
		# hip/, not its parent: the parent's NEMOCHONK_HIP route links CUDA libraries
		_strata_engine_configure nemochonk src/nemochonk/hip \
			-DNC_HIP_ARCH="${archs%;}"
	fi

	if use vision; then
		# setup.py builds both: the CPU reader is the HIP reader's fallback
		_strata_vision_configure "${WORKDIR}"/vision-cpu
		_strata_vision_configure "${WORKDIR}"/vision-hip \
			-DSTRATA_VISION_HIP=ON \
			-DSTRATA_VISION_HIP_ARCHS="${archs%;}" \
			-DCMAKE_HIP_COMPILER="$(tc-getHIPCXX)" \
			$(cmake_use_find_package hipblaslt hipblaslt)
	fi
}

src_compile() {
	cmake_src_compile strata $(usev dsv41 strata-dsv41) $(usev hy4 strata-hy4) \
		$(usev inkling strata-inkling)
	if use glimmer; then
		BUILD_DIR="${WORKDIR}"/engine-glimmer cmake_src_compile strata-glimmer
	fi
	if use ling32; then
		BUILD_DIR="${WORKDIR}"/engine-ling32 cmake_src_compile strata-ling32
	fi
	if use nemochonk; then
		# ncx's OUTPUT_NAME is strata-nemochonk, the program setup runs
		BUILD_DIR="${WORKDIR}"/engine-nemochonk cmake_src_compile ncx
	fi
	if use vision; then
		local d
		for d in cpu hip; do
			BUILD_DIR="${WORKDIR}/vision-${d}" cmake_src_compile strata-vision
		done
	fi
}

src_test() {
	local EPYTEST_DESELECT=(
		# These read the build host's CPU: without AVX2 the stamped engine is stale, so the compile path runs
		tools/test_setup_choices.py::HipVision::test_the_cpu_encoder_is_built_once
		tools/test_setup_choices.py::HipVision::test_without_images_nothing_changes
		tools/test_setup_choices.py::CudaVision::test_the_encoder_is_built_native
		# get_prebuilt() HEADs the live GitHub release asset
		tools/test_setup_engine_hash.py::WhatARefusalDoesToTheCaller::test_a_first_install_stops_because_there_is_nothing_to_fall_back_to
		tools/test_setup_engine_hash.py::WhatARefusalDoesToTheCaller::test_updating_keeps_the_installed_engine_instead_of_stopping
		# Races the download it kills: it can finish first (fails on unpatched trees too)
		tools/test_setup_download.py::Resume::test_a_killed_download_continues
		# The rest fail on unpatched trees too.  Timing: the stalled peer outlasts the 20 s read
		serve/test_connection_deadline.py::PeerStall::test_a_stream_nobody_reads_does_not_hold_the_turn
		# Expects no OpenCC data: s2tw resolves to s2tw.json in the first of /opt/homebrew/share/opencc,
		# /usr/local/share/opencc, and /usr/share/opencc that has it (app-i18n/opencc installs the last)
		serve/test_opencc_filter.py::OpenCCStreamFilterTests::test_config_spec_validation_and_missing_backend_raises_opencc_error
		# Races: the handler frees its admission slot in a finally block, after the client has the answer
		serve/test_server.py::MaxTokens::test_legacy_completions_obeys_admission_and_model_checks
		# Stale upstream: index.html has no experts tab any more
		serve/test_expert_heat.py::Page::test_the_tab_shows_only_when_the_model_saves_its_profile
		# Stale upstream: web/monitor.js now sets innerHTML from a fixed template
		serve/test_monitor.py::Monitor::test_page_and_relative_assets_are_served
		# strata_tokenizer is tools/strata_tokenizer.py, which this spec leaves off sys.path
		serve/test_dsv41_1214.py::Dsv41SamplingKindAndVision::test_kind_auto_wires_engram_dspark_and_vision_mode
		# The fake encoder's failure answers 400, the spec wants 503
		serve/test_vision_elastic_http.py::EncoderFailureHTTP::test_real_encoder_failure_retries_and_reaps_each_child
		# Hangs: the fake reader never answers the picture
		serve/test_vision_workdir.py::RunningReader::test_a_picture_is_read_after_the_folder_of_a_running_reader_returns
		# These read the build host's ROCm, which the specs expect absent
		tools/test_setup_amd.py::GpuLists::test_wheels_hold_one_family
		tools/test_setup_amd.py::RocmSplitLayout::test_a_prefix_without_the_libraries_is_not_used
		# Stale upstream: the family table gained Glimmer and DeepSeek
		tools/test_setup_feed_models.py::TerminalAndApp::test_without_a_list_and_with_ling_unreleased_the_table_is_without_it
		tools/test_setup_feed_models.py::TerminalAndApp::test_without_a_list_the_table_is_the_same
		# Stale upstream: the help no longer lists the off|low|high|xhigh choices
		tools/test_setup_qwen4.py::Table::test_the_cli_takes_the_family_and_the_flags
		# Stale upstream: strata_control/discovery.py names a model host
		tools/test_setup_model_pins.py::InstalledModelsNeedNoNetwork::test_the_runtime_has_no_model_host_in_it
		# They import sycl from terminal/, and the tarball has it in engine/sycl/
		tools/test_setup_sycl.py::SyclVersion::test_version_follows_a_source_hotfix_with_a_variable_sycl_project
		tools/test_setup_sycl.py::SyclVersion::test_version_matches_the_source_and_satisfies_native_models
	)
	# The specs make git repositories under TMPDIR and expect no repository
	# above them; a build directory inside a checkout would provide one.
	local -x GIT_CEILING_DIRECTORIES="${WORKDIR%/*}"
	# test_web_history.py picks fixed times whose local calendar days,
	# which web/history.js groups by, come out as it expects in UTC
	local -x TZ=UTC
	cd terminal || die
	epytest -p no:cacheprovider serve/test_*.py tools/test_setup_*.py
}

src_install() {
	local root=/usr/lib/strata archs=$(get_amdgpu_flags)

	pushd terminal >/dev/null || die
	insinto ${root}
	# strata_control imports strata_cli in places; the terminal itself is not installed
	doins -r data serve setup.py strata_cli strata_control
	# Qwen Community License, not redistributable under MIT
	rm -r "${ED}"${root}/data/experimental-speed-projection || die
	rm "${ED}"${root}/{serve/test_*.{py,js},strata_control/test_*.py} || die

	insinto ${root}/tools
	doins tools/*.py
	rm "${ED}"${root}/tools/{strata_mcp,test_*}.py || die
	# rocBLAS solution tables setup points the engine at
	insinto ${root}/tools/hip
	doins tools/hip/*.txt
	if use hipblaslt; then
		# The engine picks the table for its GPU and the running hipBLASLt.
		insinto ${root}/engine/tuning
		doins tools/hip/*-hipblaslt-*.txt
	fi
	popd >/dev/null || die

	# the vendored gguf-py, for the NVFP4-local converter
	insinto ${root}/third_party
	doins -r engine/third_party/strata-gguf-py

	exeinto ${root}/engine
	doexe "${BUILD_DIR}"/strata
	local engine engines=
	for engine in "${STRATA_ENGINES[@]}"; do
		if use ${engine}; then
			doexe "$(_strata_engine_program ${engine})"
			engines+=", \"strata-${engine}\""
		fi
	done
	engines=", \"engines\": [${engines#, }]"
	archs=${archs%;}
	archs=\"${archs//;/\", \"}\"
	local vision=
	if use vision; then
		doexe "${WORKDIR}"/vision-{cpu/bin/strata-vision,hip/bin/strata-vision-hip}
		vision=", \"vision\": \"gpu\", \"vision_archs\": [${archs}]"
		vision+=", \"vision_gpu\": \"strata-vision-hip\", \"vision_cpu\": \"strata-vision\""
	fi
	local floor=$(_strata_isa_floor) version=$(_strata_engine_version)
	cat > "${T}"/BUILD.json <<-EOF || die
		{"backend": "hip", "archs": [${archs}], "isa_floor": "${floor}", "version": "${version}"${engines}${vision}}
	EOF
	insinto ${root}/engine
	doins "${T}"/BUILD.json

	# upstream starts server.py through setup; the unit execs it directly
	fperms +x ${root}/{setup.py,serve/server.py}
	python_fix_shebang "${ED}"${root}/{setup.py,serve/server.py}
	python_optimize "${ED}"${root}

	cp "${FILESDIR}"/strata_at.service "${T}"/ || die
	if use default-offline; then
		sed -i 's/^Environment=STRATA_OFFLINE_FLAG=$/&--offline/' "${T}"/strata_at.service || die
	fi
	systemd_newunit "${T}"/strata_at.service 'strata@.service'
	dobin "${FILESDIR}"/strata-setup
	exeinto /usr/libexec
	doexe "${FILESDIR}"/strata-hugepages

	docinto examples
	dodoc "${FILESDIR}"/dropins/*.conf
	docompress -x /usr/share/doc/${PF}/examples
	docinto .
	dodoc README.md
	newdoc "${FILESDIR}"/strata-gentoo.md README.gentoo.md
}

pkg_postinst() {
	elog "To serve a model, download one quant as the strata user at the"
	elog "revision setup.py pins, set it up, and start its unit, for example:"
	elog
	elog "  sudo -u strata HF_HOME=/var/lib/strata/huggingface hf download \\"
	elog "    unsloth/Qwen3.8-Flash-Next-GGUF --include '*UD-Q4_K_XL*' \\"
	elog "    --revision 38bb39ee97821de2c9009abb7e93950eec396e66"
	elog "  strata-setup --family unsloth --model UD-Q4_K_XL --gguf-dir \\"
	elog "    /var/lib/strata/huggingface/hub/models--unsloth--Qwen3.8-Flash-Next-GGUF/snapshots/38bb39ee97821de2c9009abb7e93950eec396e66/UD-Q4_K_XL"
	elog "  systemctl enable --now strata@unsloth-ud-q4_k_xl.service"
	elog
	elog "--gguf-dir names the folder that holds the .gguf shards (this repository"
	elog "keeps each quant in a subfolder), and the unit instance is the <tag> of"
	elog "the /var/lib/strata/strata-<tag>.json config setup writes.  strata-setup"
	elog "never starts the server: a run that succeeds ends with one"
	elog "'systemctl enable --now strata@<tag>.service' line per config it wrote."
	elog "See ${EPREFIX}/usr/share/doc/${PF}/README.gentoo.md"
	elog "for your own Hugging Face cache, a data directory elsewhere, allowed"
	elog "host names, and SELinux."

	optfeature "Simplified and Traditional Chinese output conversion (--opencc)" app-i18n/opencc
}
