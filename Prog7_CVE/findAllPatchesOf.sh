#!/bin/bash

# Find dependencies from previous patches 
#EXAMPLE: file net/ipv6/exthdrs.c
#
#use git log -L '</from/>,</to/>:<file>
# slash for /xxx/ is regular expression for xxx
#
#git log -L '/ipv6_rpl_srh_rcv/,/^}/:net/ipv6/exthdrs.c'
#
#------
#see also
#https://chatgpt.com/g/g-p-68ef553972a08191b229712f2bf4e770-git/c/6aff0e22-5bac-83ed-b82b-80b7a1137a4d 



if [ "$#" -ne 2 ]; then
    echo "Usage: $0 <FUNCTION_NAME> <INFILE>"
    exit 1
fi

LOGFILE=$1.log
FUNC_NAME=/$1/
INFILE=$2

git log -L "${FUNC_NAME},/^}/:${INFILE}" > $LOGFILE

 