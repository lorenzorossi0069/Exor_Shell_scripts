#!/bin/bash

# RAW script to rebuild all

dateNow=$(date '+%Y-%m-%d')
logFileName=$0_${dateNow}.log
echo "saving in file $logFileName"


cleanAllObjects() {
	cd /home/me/WS_1TB/CVE/imx6linux
	#clean object for arm64
	source /opt/exorintos-2.x.x/2.x.x/environment-setup-aarch64-poky-linux;CFLAGS="";LDFLAGS=""
	make mrproper
	#clean object for arm, for all platform (imx, TI and stm32)
	source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""
	make mrproper
	cd /home/me/WS_1TB/CVE/lke
	make mrproper
	cd /home/me/WS_1TB/CVE/stm32_linux
	make mrproper
}

buildAllAndLogErrors () {
	
	#1
	echo "build for imx arm64" >&2
	cd /home/me/WS_1TB/CVE/imx6linux
	git switch lf-5.10.y
	source /opt/exorintos-2.x.x/2.x.x/environment-setup-aarch64-poky-linux;CFLAGS="";LDFLAGS=""
	for defcfg in $(ls arch/arm64/configs/ | grep "_defconfig") ; do echo "using $defcfg" >&2  ; make $defcfg ; make Image -j8; make modules -j8 ;  done 
	
	#2
	echo "build for imx arm32" >&2
	cd /home/me/WS_1TB/CVE/imx6linux
	git switch lf-5.10.y
	source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""
	for defcfg in $(ls arch/arm/configs/ | grep "_defconfig") ; do echo "using $defcfg" >&2 ; make $defcfg ; make zImage -j8; make modules -j8 ;  done 
	
	#3 
	echo "build for TI (lke) arm32" >&2
	cd /home/me/WS_1TB/CVE/lke
	git switch ti-rt-linux-5.10.y
	source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""
	for defcfg in $(ls arch/arm/configs/ | grep "_defconfig") ; do echo "using $defcfg" >&2 ; make $defcfg ; make zImage -j8; make modules -j8 ;  done 
	
	#4 
	echo "build for stm32 arm32" >&2
	cd /home/me/WS_1TB/CVE/stm32_linux
	git switch v5.10-stm32mp
	source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""
	for defcfg in $(ls arch/arm/configs/ | grep "_defconfig") ; do echo "using $defcfg" >&2 ; make $defcfg ; make zImage -j8; make modules -j8 ;  done 
}



echo "Do you want to cleanup of all objects with mrproper? [y/N]?"; read dummy
if [[ $dummy == "y" ]] ; then
	echo "cleaning up..."
	cleanAllObjects
else
	echo "rebuild All without initial cleanup"
fi

echo "rebuilding ALL and saving log into (fixed-name-file) $logFileName"
buildAllAndLogErrors 2> $logFileName

