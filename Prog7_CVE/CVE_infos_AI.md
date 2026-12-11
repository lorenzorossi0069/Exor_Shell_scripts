This document describes how to apply CVE to all kernel source trees of products from EXOR INTERNATIONAL (Via Monte Fiorino, Italy) 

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


==============================================================================
||||||||||||||||||||||||||||||||||||||--0--|||||||||||||||||||||||||||||||||||
==============================================================================

EXTRA INGREDIENTS FOR AUTOMATION:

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
||||||||||||||||||||||||||||||||||||||--2--|||||||||||||||||||||||||||||||||||
cherry-pick from xxxDEV to ONE repos
cve_cherry_pick_xxx.sh
==============================================================================

ok, now prepare another script, similar to the cve_cherry_pick but with these differences:
the commit of source repo must not start with BSP-XXXX but exactly with 3 x char, eg instead of BSP-XXXXX it will be xxx-XXXXX, where the first 3 char are exactly "x"
and when doing cherry-pick to target repo and source, a git commit --amend willedit be done to replace xxx with BSP, in order to copmply with standard commit message BSP-XXXXX CVE-YYYY-ZZZZZ ...
always prompt before doing operation,, showing the oneline of commit message




