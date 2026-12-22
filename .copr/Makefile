.PHONY: srpm
srpm:
	dnf -y install rpm-build rpmdevtools
	bash ./build-srpm.sh "$(outdir)"
