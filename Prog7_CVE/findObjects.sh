#!/bin/bash

dateNow=$(date '+%Y-%m-%d %H:%M:%S')
currPwd=$PWD

for FOLD in lke imx6linux stm32_linux ; do
	RESULT_FILE=objects_in_${FOLD}_$(date '+%Y-%m-%d').txt
	#create (new) file
	echo "object files in ${FOLD} ($dateNow)" > ${currPwd}/${RESULT_FILE}
	cd ${FOLD}
	find . -name "*.o"  >> ${currPwd}/${RESULT_FILE}
	find . -name "*.ko"  >> ${currPwd}/${RESULT_FILE}
	cd $currPwd
done

