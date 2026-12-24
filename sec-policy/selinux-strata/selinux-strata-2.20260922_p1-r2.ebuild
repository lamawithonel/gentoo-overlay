# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

MODS="strata"
POLICY_FILES="strata.te strata.fc strata.if"

inherit selinux-policy-2

DESCRIPTION="SELinux policy for sci-ml/strata"

KEYWORDS="~amd64 ~arm64"

# This version tracks base policy 2.20260922, which labels /dev/kfd
# xserver_misc_device_t, so the patch drops the module's own hsa_device_t.
POLICY_PATCH=( "${FILESDIR}"/${PN}-2.20260922-xserver-misc.patch )

# semanage labels the server port in pkg_postinst and pkg_postrm.
IDEPEND="sys-apps/selinux-python"

pkg_postinst() {
	selinux-policy-2_pkg_postinst

	# On an upgrade from an older base, the base merges first while the
	# older strata module still labels /dev/kfd, so the base's load and
	# the eclass's full reload both fail.  The eclass then loads only this
	# module, which leaves the old base in the store.  Reload every module
	# of each store (EAPI 8 picks them by USE, not POLICY_TYPES).
	local root_opts=() store
	[[ -n ${ROOT} ]] && root_opts=( -p "${ROOT}" -n )
	for store in targeted strict mcs mls; do
		use selinux_policy_types_${store} || continue
		semodule "${root_opts[@]}" -s ${store} \
			-i "${ROOT}"/usr/share/selinux/${store}/*.pp \
			|| ewarn "Failed to reload the ${store} store.  Run: semodule -s ${store} -i /usr/share/selinux/${store}/*.pp"
	done

	# semanage has no ROOT option and would edit the build host's store.
	if [[ -n ${ROOT} ]]; then
		elog "Label the Strata port on the target system with:"
		elog "  semanage port -a -t strata_port_t -p tcp 8095"
		return
	fi

	# acct-user/strata owns /var/lib/strata and may merge before this
	# module, and the eclass relabels only packages that depend on it.
	[[ -d ${EROOT}/var/lib/strata ]] && restorecon -R "${EROOT}"/var/lib/strata
	# udev labels /dev/kfd when it creates the node at boot, so the node
	# keeps the hsa_device_t label an older strata module gave it.
	[[ -c /dev/kfd ]] && restorecon /dev/kfd

	# Label every store the eclass loads the module into.  -m covers a
	# port that already carries a local label.
	for store in targeted strict mcs mls; do
		use selinux_policy_types_${store} || continue
		semanage port -S ${store} -a -t strata_port_t -p tcp 8095 2>/dev/null \
			|| semanage port -S ${store} -m -t strata_port_t -p tcp 8095 \
			|| ewarn "Failed to label tcp 8095 as strata_port_t in the ${store} store."
	done
}

pkg_postrm() {
	# Drop the port label before the eclass unloads the module: a local
	# port label that still names strata_port_t blocks the removal.
	if [[ -z ${ROOT} && -z ${REPLACED_BY_VERSION} ]]; then
		local store
		for store in targeted strict mcs mls; do
			use selinux_policy_types_${store} || continue
			semanage port -S ${store} -d -p tcp 8095 \
				|| ewarn "Failed to remove the strata_port_t label from tcp 8095 in the ${store} store."
		done
	fi

	selinux-policy-2_pkg_postrm
}
