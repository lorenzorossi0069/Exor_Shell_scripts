# CVE automation

This document describes helping tools to apply CVE related to linux kernels 5.10.y
In the second part contains the prompts used to produce the various scripts
The same scripts can also be documented/recreated starting with Claude's generated *.md files with the same name as *.sh
Read also INFO_script_cheatsheet.mdINFO_script_cheatsheet.md


The scripts here, allows this workflow:
1) apply a patch manually to a single branch
2) use cve_cherry_pick.sh to transfer the same commit to all other kernel branches 
3) use releaseKernelsAndRecipes.sh to push committed kernel, and update yocto-meta-exorint recipes
4) update ticket on Jira  (still manual operation)

Note about point 1:
In cases when a patch requires other preliminary patches, it is possible to manually look history of function in a file with findAllPatchesOf.sh <FUNCTION_NAME> <FILE>
This approach works for patches relative to functions in files. It is not very good in particular cases, like a patch to a Makefile
If a patch is not found for the kernel that we are working with (here 5.10.y), it may have not (yet) backported), 
so in this case it is possible to look for it on nearest most recent kernel (eg 5.15.y and so on)
The complete delegation of analisys of above two problems to AI is promising: 
it often provides names of prerequisite patches, link to source tree, or even porting to suit to custom kernel

Note about point 4:
This step is still manually done. Also here AI could help


## GENERAL INFORMATIONS
There are 3 kernel source trees under the same folder (/home/me/WS/CVE)

first source tree is for IMX platform and it is under
cd /home/me/WS/CVE/imx6linux
For this there are two branches that can be selected with commands
$ git checkout lf-5.10.y-unstable
$ git checkout lf-5.10.y

second source tree is for TI platform and it is under
cd /home/me/WS/CVE/lke
For this there are three branches that can be selected with commands
$ git checkout ti-rt-linux-5.10.y-unstable
$ git checkout ti-rt-linux-5.10.y
$ git checkout ti-rt-linux-5.10.y_pgd_ca
 
third source tree is for STM32 platform and it is under
cd /home/me/WS/CVE/stm32_linux
For this there are two branches that can be selected with commands
$ git checkout v5.10-stm32mp-unstable
$ git checkout v5.10-stm32mp

IMPORTANT: before working on any branch, do a git pull --rebase, in order to synchronize with recent modifications done from somebody else and sorting possible unpushed local commits on top of remote pulled commits

Before building kernel, it is necessary to setup build environment, and this it is different between ARM64 or ARM
for ARM64:
$ source /opt/exorintos-2.x.x/2.x.x/environment-setup-aarch64-poky-linux;CFLAGS="";LDFLAGS=""

while for ARM:
source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""

Once build environment has been set up, a specific kernel is built based on the .config file found in source tree root.
The right .config file to be used is taken from a list of files ending with _defconfig, which are found respectively:
for ARM64 in folder arch/arm64/configs/
for ARM in folder arch/arm/configs/
The operation of saving a copy of it as .config in root source tree is done by calling the command
$ make *_defconfig
where *_defconfig is any file found in arch/arm64/configs/ and ending with _defconfig
to find all of them use the command
$ ls | grep _defconfig

Once the right .config has been set, the specific kernel is build (assuming to use 8 cores) with:
For ARM64
$ make Image -j8
For ARM
$ make zImage -j8

and for all ARMs, the modules are built with:
$ make modules -j8

There are source files which are not used to build any kernel (based on all used *_defconfig), so if a CVE affect such files, they need to be marked as potentially vulnerable, but they do not need to be patched until a future build will require them
This is done adding a line with a directive #error <CVE-YYYY-XXXX> at the beginning of *.c file
in case a future *_defconfig will cause kernel to include this file, the compile will show error message, indicating the needed CVE.
There must be more lines with directive #error <CVE-YYYY-XXXX> at the beginning of *.c file: one for each CVE.
for example:
#error CVE-2024-56615
#error CVE-2024-26885
#error CVE-2025-21853
This operation is called whitelisting.

A way to find which files are needed, is to build the kernel using all *_defconfig files as said above, without doing any clean operation like make clean or make mrproper after each build, so at the end it will be found at least one object file with the same name of used source file, while those source files which are not build by any *_defconfig, will no produce the corresponding object file, and they can be whitelisted (with directive #error <CVE-YYYY-XXXX>  at the beginning)

The command to do multiple build:
for ARM64:
$ for defcfg in $(ls arch/arm64/configs/ | grep "_defconfig") ; do echo "using $defcfg" ; make $defcfg ; make Image -j8; make modules -j8 ;  done
while for ARM:
$ for defcfg in $(ls arch/arm/configs/ | grep "_defconfig") ; do echo "using $defcfg" ; make $defcfg ; make zImage -j8; make modules -j8 ;  done
IMPORTANT: in the above loops do never call make clean or make mrproper, otherwise some filenames can be get lost from lists

The above operation has to be done for all ARM64 and all ARM (only IMX has both, while TI and ST have only ARM, so there are 4 case altogether)
When each of these cases has been finished, the name of built objet can be gathered into a file with commands like following
( <PLATFORM> must be relaced to identify the source trees name: imx, lke or stm32)
$ find . -name "*.o"  >  objectsList_<PLATFORM>.txt
$ find . -name "*.ko" >> objectsList_<PLATFORM>.txt

IMPORTANT: after a patch has been applied and committed locally, before pushing to remote, synchronize with any latest upate pushed by somebody else in meanwhile doing
git pull --rebase


#Patch
IMPORTANT: before applying a patch it is good to check it with dry--run to be sure it does not have problems, if it is OK, it is possible to apply patch without dry--run.

#Commit after Patch
Once all the patches of CVE has been applied on current local working branch, a commit must be done, so that to have one commit for one CVE, corresponding to the ticket for that CVE.

IMPORTANT: The commit must have always the following format, so that Jira can find commits associated to ticket history:
<Ticket_ID> + blank space + <CVE_ID> + blank space + <Title of the patch> + optional text copied from CVE description itself
example:
git commit -m "BSP-1234 CVE-2024-56615 correction od possible stack overflow [...]"

The commit must correspond to a single CVE

After the commit on the working branch (unstable), use a cherry pick to transfer changes on final (stable) target branch

Tip : it is possible to do a cherry pick to copy a commit not only from one branch to the other of the same a repo, but also on branches of other repos.
This makes sense because kernels are similar. In particular imx6linux and ti are very close, while stm32 has been updated with CVEs till 05-2025.
In any case the command 

$ git remote -v

should show
origin	git@bitbucket.org:exorint/imx6linux.git (fetch)
origin	git@bitbucket.org:exorint/imx6linux.git (push)

and it is possible to create a kind of shortcut to branches of other repos as if they were branches of used repo:
$ git remote add <virtual-branch> <../path_of_other repo>
for example, with imx6linux:

$ git remote -v
origin	git@bitbucket.org:exorint/imx6linux.git (fetch)
origin	git@bitbucket.org:exorint/imx6linux.git (push)


#edit ticket on atlassian.
a web link should be prompted, for example:
https://exorint.atlassian.net/issues?filter=15287

In this page there is a filter, like for example
project = "BSP" and type = CVE and status NOT IN (Closed) 
and "CVE Package Name[Short text]" ~ linux
and "CVE EPSS Rating (Scaled)[Number]" >= 5000 and "CVE Rating[Number]" >= 4
ORDER BY cf[11209] DESC, priority DESC, due ASC, created DESC

and a list of links to tickets.
make sure that the priority column sorts tickets with highest at top, and start clicking on the first sorted
An example of link is: 
https://nvd.nist.gov/vuln/detail/cve-2026-52999
which contains a description of the issue and a further list of links pointing to patches, which are all equivalent, so it is possible to click randomly one of them.
The patch start with a line like for example:
diff --git a/net/netfilter/nfnetlink_osf.c b/net/netfilter/nfnetlink_osf.c
so the name of affected file is /nfnetlink_osf.c
At this point the name of file, without extension (*.c) must be find into the list of objects, like o_string_file.txt or ko_string_file.txt

If the name is found, with *.o or *.ko extension, it means that the *.c source file is used and patch must be applied, 
trying before that dry--run shows no problems and stopping otherwise.

If there isn't any occurence of file (nfnetlink_osf in the example), the file is not used and the CVE can be whitelisted, 
which means just edit file net/netfilter/nfnetlink_osf.c adding at the beginning of file the pragma directive #error followed by CVE number, for example in this case:
#error CVE-2026-52999 

A check to do is to launch a build of both kernel and modules, whith a valid .config, for example:
$ make us04_defconfig
$ make Image -j8
$ make modules
if the build is done without errors, the whitelist is safe

If a pragma #error directive is already found with another CVE in the file, it means that this file was already whitelisted,
so there is no need to check if build yelds no error,
and a new line with pragma #error directive must be added to this file, to mark its dependence also on the new CVE.

The ticket must be formally closed by editing fields on atlassian web page by editing some fields:
Let us consider as example always the link https://exorint.atlassian.net/browse/BSP-23878 which refers to CVE-2026-52999
The items to edit are:
1) Fix Build/s
if it is a whitelist, it must be filled with "N/A" (be careful not to use "NA": the slash "/" is needed for reporting reasons)
else, if it refers to a build, its number is found in yocto recipe yocto-meta-exorint





## EXTRA INGREDIENTS FOR AUTOMATION:

) 
grep '^+++ b/' <CVEpatch>.patch | sed 's|+++ b/||'


	
echo "build for IMX ARM64: IMX only"
source /opt/exorintos-2.x.x/2.x.x/environment-setup-aarch64-poky-linux;CFLAGS="";LDFLAGS=""
repo=imx6linux
cd $HOME/WS/CVE/$repo

#for defcfg in $(ls arch/arm64/configs/ | grep "_defconfig") ; do 

for defcfg in us04_defconfig us04_fastboot_defconfig us04_ma22_defconfig us04_secure_defconfig us04_xsafety_wtsn_defconfig us04_xsafety_wtsn_secure_defconfig us06_ci24_defconfig imx6nsom_secure_defconfig ; do

	echo "using $defcfg" ; 
	make $defcfg ; 
	make Image -j8; make modules -j8 2>> arm64_$defcfg.log;   
done
echo "gathering object of ${PWD}";

cd $HOME/WS/CVE/imx6linux
find . -name '*.o'  >  $HOME/WS/CVE/objList_imx6linux.txt
find . -name '*.ko' >> $HOME/WS/CVE/objList_imx6linux.txt
cd ..
cd $HOME/WS/CVE/lke
find . -name '*.o'  >  $HOME/WS/CVE/objList_lke.txt
find . -name '*.ko' >> $HOME/WS/CVE/objList_lke.txt
cd ..
cd $HOME/WS/CVE/stm32_linux
find . -name '*.o'  >  $HOME/WS/CVE/objList_stm.txt
find . -name '*.ko' >> $HOME/WS/CVE/objList_stm.txt
cd ..

echo "build for all arm(32):"
source /opt/exorintos-3.x.x/3.x.x/environment-setup-cortexa8hf-neon-poky-linux-gnueabi;CFLAGS="";LDFLAGS=""
for repo in imx6linux lke stm32_linux ; do
	cd $HOME/WS/CVE/$repo
	for defcfg in $(ls arch/arm/configs/ | grep "_defconfig") ; do 
		echo "using $defcfg" ; 
		make $defcfg ; 
		make zImage -j8; make modules -j8 2>> arm32_stderr_$defcfg.log;  
	done
	echo "gathering object of ${PWD}";
	find . -name '*.o'  >  $HOME/WS/CVE/objList32_${repo}.txt
	find . -name '*.ko' >> $HOME/WS/CVE/objList32_${repo}.txt
done


echo "ONLY gathering arm32 object filenames"
for repo in imx6linux lke stm32_linux ; do
	cd $HOME/WS/CVE/$repo
	echo "gathering object of ${PWD}";
	find . -name '*.o'  >  $HOME/WS/CVE/objList32_${repo}.txt
	find . -name '*.ko' >> $HOME/WS/CVE/objList32_${repo}.txt
done

echo "ONLY gathering arm64 object filenames"
cd $HOME/WS/CVE/imx6linux
echo "gathering object of ${PWD}";
find . -name '*.o'  >  $HOME/WS/CVE/objList32_${repo}.txt
find . -name '*.ko' >> $HOME/WS/CVE/objList32_${repo}.txt


## PROMPTS USED TO GENERATE SCRIPTS
Refer also to *.md with same name as *.sh script

==============================================================================
||||||||||||||||||||||||||||||||||||||--1--|||||||||||||||||||||||||||||||||||
check_cve_commits.sh
==============================================================================

use a given list of repos and branches, with for now is described hereafter
~/WS/CVE/lke, branch ti-rt-linux-5.10.y_pgd_ca
~/WS/CVE/lke, branch ti-rt-linux-5.10.y-unstable
~/WS/CVE/lke, branch ti-rt-linux-5.10.y
~/WS/CVE/imx6linux, branch lf-5.10.y
~/WS/CVE/imx6linux, branch lf-5.10.y-unstable
~/WS/CVE/stm32_linux, branch v5.10-stm32mp

using git log I want to check that all of them have the same last N commit message, where N is a number asked before starting. 
Each commit must mandatorily start with BSP- and have a form like BSP-xxxx CVE-YYYY-xxxxx followed by any text.
During this test there is no need to edit anything, and inform user if in some of them a commit is not found or commit message is different from others.

as aside work, also write a shell script to do this
Name it check_cve_commits.sh



==============================================================================
||||||||||||||||||||||||||||||||||||||--2--|||||||||||||||||||||||||||||||||||
cherry-pick from xxxDEV to ONE repos
cve_cherry_pick_xxx.sh
==============================================================================

ok, now prepare another script, similar to the cve_cherry_pick but with these differences:
the commit of source repo must not start with BSP-XXXX but exactly with 3 x char, eg instead of BSP-XXXXX it will be xxx-XXXXX, where the first 3 char are exactly "x"
and when doing cherry-pick to target repo and source, a git commit --amend willedit be done to replace xxx with BSP, in order to copmply with standard commit message BSP-XXXXX CVE-YYYY-ZZZZZ ...
always prompt before doing operation,, showing the oneline of commit message


==============================================================================
||||||||||||||||||||||||||||||||||||||--3--|||||||||||||||||||||||||||||||||||
replicate cherry-pick FROM ONE to ALL OTHER repos
cve_cherry_pick.sh
==============================================================================
prepare a script to cherry-pick a given commit (or the last one if not specified) from the currently selected repo and branch to all other repos and branch of the known list of repos and branches of *.md memory file, following these instructions:
prompt for source repo and branch. If not specified take the current.
prompt for commit ID to cherry pick. If not specified take the last one.
prompt for target repo and branch. List options with git branch.
move to target repo and do a git switch to selected target branch.
If target repo is different from source repo, do a git fetch remote virtLKE.
check if a commit with the same message already exists in target repo, by searching for string that begin with BSP-XXXXX CVE-YYYY-ZZZZZ, and if it is found, exit saying "commit already found in target repo!",
else do a git cherry-pick of source commit ID.
At end show git log of last commit, to show it has been added.

==============================================================================
||||||||||||||||||||||||||||||||||||||--4|||||||||||||||||||||||||||||||||||
prepare file of new kernel version for next BSP
commitChangesList.sh [-o <FILE[commitChangesList.txt]>]
==============================================================================
prepare a script which moves to folder (currently it is) ~/WS/CVE/
then move into each subfolder and branch specified in file_listing_repos_and_branches_for_Kernel.md
for each of them do:
 git pull --rebase
 find the last commit pushed to origin and save it as pushed_commit
 find the last commit (HEAD) and save it as local_commit
 check that the local_commit is ahead of pushed_commit
repeat this for all items of file_listing_repos_and_branches_for_Kernel.md
save into a file the following infos

<repo>	<branch>		   = from <pushed_commit> to <local_commit>
example 
LKE     ti-rt-linux-5.10.y = from c9f59ac99b28c8cda133c55393d1dbfd3197c948 to 85513c7097d22e26d28d3e616ebe562992337297
name this script as commitChangesList.sh, write also a commitChangesList.md and let claude project know about it
suggest me if there are more suitable names for indicated variables and filename


==============================================================================
||||||||||||||||||||||||||||||||||||||--5--|||||||||||||||||||||||||||||||||||
INFO FILE: bb files for yocto bb recipes
file_listing_branches_and_recipes_for_YoctoBSP.md 
==============================================================================
prepare a file named file_listing_branches_and_recipes_for_YoctoBSP.md used to have a fixed file containing items.
This file will tell which yocto bb recipes file should be found under each branch in (currentrly) path ~/WS/CVE/yocto-meta-exorint/recipes-kernel/linux 

for git switch exorint-3.x.x following files should be found:
linux-imx-rt_5.10.bb
linux-stm_5.10.bb
linux-ti_5.10.bb

for git switch exorint-scarthgap following files should be found:
linux-imx-rt_5.10.bb 
linux-ti_5.10.bb 

for git switch exorint-scarthgap-ab following files should be found:
linux-imx-rt_5.10.bb
linux-ti_5.10.bb 

for git switchexorint-scarthgap-unstable following files should be found:
linux-imx-rt_5.10.bb
linux-ti_5.10.bb 



==============================================================================
||||||||||||||||||||||||||||||||||||||--6--|||||||||||||||||||||||||||||||||||
Update kernel commit into BSP
update_yocto_srcrev.sh 
==============================================================================
prepare a script which uses informations found in following files:
1) file_listing_branches_and_recipes_for_YoctoBSP.md
2) commitChangesList.txt (its first line starting with # is a comment)

Move to folder of yocto recipes for BSP (currently found in) ~/WS/CVE/yocto-meta-exorint/recipes-kernel/linux
do a git switch to any yocto branch listed in file file_listing_branches_and_recipes_for_YoctoBSP.md (column named "Branch") and then a git pull --rebase
for each switch:
 verify that there are the yocto recipe files listed in same file (column named "Recipe")
 edit each of these files as follows:
  find values (strings among "") of following variables 
	SRCNAME: it appears only once in each file, and it is the name of the kernel repo (currently first column of commitChangesList.txt)
	Then there may be one or more couples of variables (in two consecutive lines) 
	SRCBRANCH: it is the name of the kernel branch of selected kernel repo (currently second column of commitChangesList.txt)
	SRCREV: it is the last known pushed_commit (before git pull --rebase) that is the value after from in file commitChangesList.txt (currently third column of commitChangesList.txt)
 for example:
	SRCNAME = "imx6linux"
	SRCBRANCH = "lf-5.10.y"
	SRCREV = "9d83f3cf7e0dc719f51451f94eeee7b03973c4a0"
 there is always only one SRCNAME for each file, but in some files there may be two sets SRCBRANCH and two SRCREV values,
 so in these cases repeat operations for each set
 
 use lines of file commitChangesList.txt and identify its line containing:
  repo = value of SRCNAME
  branch = value of SRCBRANCH
  and check if read value of SRCREV is the same as pushed_commit in file commitChangesList.txt (that is the value after "from")
  if they differ, check if it SRCREV appears in a previous commit, inform user that SRCREV has changed, 
  and ask if user wants to continue, replacing the found SRCREV with local_commit of commitChangesList.txt (that is the value after "to").
  At the end, in the bb recipe file SRCREV value will be replaced with local_commit
  
  before writing prompt user to confirm change from ... to ...
  


For example we have an yocto recipe file:

DESCRIPTION = "Linux TI Kernel"
SECTION = "kernel"
LICENSE = "GPL-2.0-only"
LIC_FILES_CHKSUM = "file://COPYING;md5=6bc538ed5bd9a7fc9398086aedcd7e46"

SRCNAME = "lke"
SRCBRANCH = "ti-rt-linux-5.10.y"
SRCREV = "9ccb92c46aee4b4a714e089f5e8ccb97721f9005"

SRCBRANCH:us01-ca16 = "ti-rt-linux-5.10.y_pgd_ca"
SRCREV:us01-ca16 = "c9f59ac99b28c8cda133c55393d1dbfd3197c948"

[...]

and in commitChangesList.txt we have lines:
# repo       branch                      = from pushed_commit                            to local_commit
lke          ti-rt-linux-5.10.y_pgd_ca   = from c9f59ac99b28c8cda133c55393d1dbfd3197c948 to 85513c7097d22e26d28d3e616ebe562992337297
lke          ti-rt-linux-5.10.y-unstable = from afa565267dd5e782bdae206a29e3f6462256e2ab to 1e1cec8a80a5a148bc0bfe118706d105b2cc1027
lke          ti-rt-linux-5.10.y          = from 9ccb92c46aee4b4a714e089f5e8ccb97721f9005 to 027dc08c200d37c6f52480a2fdd46aa1a457bb50
imx6linux    lf-5.10.y                   = from 9d83f3cf7e0dc719f51451f94eeee7b03973c4a0 to ee32a0a02358f4a47ce3b6f52e7312c24e5e053e
imx6linux    lf-5.10.y-unstable          = from e420a862b68e3bf67d07ff2e27850ae9349c7814 to e57fa3d511fbfd3b3cd149d968de177b3b114be9
stm32_linux  v5.10-stm32mp               = from ed3bf13f3c60e5b2e26a98040217ef2b9e2f3c1b to 7eed0ac11e4490f88f74f45ed0d6c261b558ac8c

then replace 
SRCREV = "9ccb92c46aee4b4a714e089f5e8ccb97721f9005"
with 
SRCREV = "027dc08c200d37c6f52480a2fdd46aa1a457bb50"

and replace second set (which is found in this example):
SRCREV:us01-ca16 = "c9f59ac99b28c8cda133c55393d1dbfd3197c948"
with
SRCREV:us01-ca16 = "85513c7097d22e26d28d3e616ebe562992337297"

at end write also an md file to describe how to rebuild script if moved on another project


PS: Claude added also AUTOMATIC COMMIT, BUT BEFORE NEED TO AMENd XXX / bsp MESSAGERS!!!!!!!!!!!!

==============================================================================
||||||||||||||||||||||||||||||||||||||--7--|||||||||||||||||||||||||||||||||||
pushAllKernels.sh
==============================================================================
Prepare a script which switches to all repo and branches of file_listing_repos_and_branches_for_Kernel.md
and for each of them do:
check with git status that they are ready to be pushed (all stages have been committed, there are no pending operations like cherry pick)
git switch to repo and branch
git pull --rebase
git push
after each push ,before git switch, prompt user

call this script pushAllKernels.sh
prepare also an md  file to reproduce script

==============================================================================
||||||||||||||||||||||||||||||||||||||--8--|||||||||||||||||||||||||||||||||||
pushAllRecipes.sh
==============================================================================
prepare a script which moves to folder of yocto recipes for BSP (currently found in) ~/WS/CVE/yocto-meta-exorint/recipes-kernel/linux
does a git swith to all recipes of relative branch specified in file_listing_branches_and_recipes_for_YoctoBSP.md
and, for each of them does:
git pull --rebase
chech with git status if a push can be done safely
do git push
Name it pushAllRecipes.sh, prepare md file  and update claude.md

 
==============================================================================
||||||||||||||||||||||||||||||||||||||--11--|||||||||||||||||||||||||||||||||||
releaseKernelsAndRecipes.sh
Merge of previous scripts to do all the steps from when kernel patches have been committed locally up to push of yocto recipes
==============================================================================
do a single script which merges and optimizes all operation of following scripts:
 commitChangesList.sh 
 pushAllKernels.sh  
 update_yocto_srcrev.sh.
 pushAllRecipes.sh 
This new script's responsability comes from previous scripts in this order:
1) commitChangesList.sh provides a list of new commit hashes for each kernel repo's branch to have informations to update yocto recipes
2) pushAllKernels.sh is done after previous step, making making local_commit = pushed_commit for each kernel branch
3) update_yocto_srcrev.sh updates yocto recipes' SRCREV value with the new after kernel has been pushed
4) pushAllRecipes.sh pushes to origin the new recipes, poining to new kernels


==============================================================================
||||||||||||||||||||||||||||||||||||||--100--|||||||||||||||||||||||||||||||||||
night_and_after.sh
==============================================================================
prepare a script refactoring the operations of following files:
execute 
- nightRebuildToFindObjects.sh with hardwired answer y (cleanup before rebuild)
modify it in order that output file has no the .sh extension coming from $0.
Then execute instructions from 
filter_defconfigs.sh using the above output file
Then execute
-findObjects.sh 


