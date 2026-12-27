# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

MODS="radiance"
POLICY_FILES="radiance.te radiance.fc radiance.if"

inherit selinux-policy-2

DESCRIPTION="SELinux policy for sci-ml/radiance"

# The eclass requires a base policy of at least this version.  The module
# needs that: base policies from 2.20260922 label /dev/kfd
# xserver_misc_device_t, and the module has no label of its own for it.
KEYWORDS="~amd64"

pkg_postinst() {
	selinux-policy-2_pkg_postinst

	# acct-user/radiance owns /var/lib/radiance and may merge before this
	# module, and the eclass relabels only packages that depend on it.
	if [[ -z ${ROOT} && -d ${EROOT}/var/lib/radiance ]]; then
		restorecon -R "${EROOT}"/var/lib/radiance
	fi

	elog "The radiance_t domain is permissive: SELinux logs what it would deny"
	elog "and blocks nothing.  Once it enforces, model downloads will need:"
	elog "  setsebool -P radiance_download on"
}
