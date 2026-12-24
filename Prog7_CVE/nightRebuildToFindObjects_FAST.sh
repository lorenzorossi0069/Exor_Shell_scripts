#!/bin/bash

# RAW script to rebuild all

buildAllAndLogErrors () {

	test_invalid_command_1
	
	#1
	defcfg=us04_defconfig
	echo "FAST build for imx arm64i ($defcfg)" >&2
	cd /home/me/WS_1TB/CVE/imx6linux
	git switch lf-5.10.y
	source /opt/exorintos-2.x.x/2.x.x/environment-setup-aarch64-poky-linux;CFLAGS="";LDFLAGS=""
 	echo "using $defcfg" >&2  ; make $defcfg ; make Image -j8; make modules -j8 
	
	#2
	defcfg=imx6usom_defconfig
	echo "FAST build for imx arm32 ($defcfg)" >&2
	cd /home/me/WS_1TB/CVE/imx6linux
	git switch lf-5.10.y
	source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""
	echo "using $defcfg" >&2 ; make $defcfg ; make zImage -j8; make modules -j8 
	
	#3 
	defcfg=am33xxusom_defconfig
	echo "FAST build for TI (lke) arm32 ($defcfg)" >&2
	cd /home/me/WS_1TB/CVE/lke
	git switch ti-rt-linux-5.10.y
	source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""
	echo "using $defcfg" >&2 ; make $defcfg ; make zImage -j8; make modules -j8 
	
	#4 
	defcfg=zeus_defconfig
	echo "FAST build for stm32 arm32 ($defcfg)" >&2
	cd /home/me/WS_1TB/CVE/stm32_linux
	git switch v5.10-stm32mp
	source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""
	echo "using $defcfg" >&2 ; make $defcfg ; make zImage -j8; make modules -j8 
}

if [[ $# < 1 ]] ; then
	echo "needs filename (automatically saved in upper folder)"
	exit 1
else
	filename=$1
	buildAllAndLogErrors 2> $1
fi

