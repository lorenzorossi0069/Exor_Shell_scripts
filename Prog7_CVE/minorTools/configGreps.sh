#!/bin/bash

grep -rn "$1" /home/me/WS_1TB/CVE/{lke/arch/arm,lke/arch/arm64,imx6linux/arch/arm,stm32_linux/arch/arm}/configs
