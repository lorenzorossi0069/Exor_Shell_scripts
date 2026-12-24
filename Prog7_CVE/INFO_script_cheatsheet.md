INFO: manuale-degli-scripts

findAllPatchesOf.sh = è in source tree kernel_org_linux

filter_defconfigs.sh

findObjects.sh

cve_cherry_pick_xxx.sh

cve_cherry_pick.sh

check_cve_commits.sh

first_new_cve_links.py = requires url in ''

commitChangesList.sh

configGreps.sh = tool to grep defconfig in all platform's directories

nightRebuildToFindObjects_FAST.sh

nightRebuildToFindObjects.sh

orig_filter_defconfigs.sh

workInProgress_CVEs.sh = show into a *.txt the tickets in analisys FROM JIRA, via API_TOKEN

parameter files:

file_listing_repos_and_branches_for_Kernel.md

file_listing_branches_and_recipes_for_YoctoBSP.md

commitChangesList.sh = (4) prepre .txt with from / to commits + #comment line 
	can be repeated before next step (pushAllKernels.sh)

update_yocto_srcrev.sh = (6) creation of yocto_recipes_kernel_5.10_updater; cannot be repeated after a run of (7)

pushAllKernels.sh = (7) as name says (ONLY ONCE)

[check_yocto_recipes.sh = ONLY FOR TEST (see Q10 pag 26 evidenziato giallo)]

update_yocto_srcrev.sh 

pushAllRecipes.sh [-n -y ] = (8) 
	With -n nothing is switched, pulled or pushed; 
	With -y: no questions (prompt before push)
	Run order: run  in order 
	a) commitChangesList.sh (can be repeated before next step)
	b) pushAllKernels.sh  
	c) update_yocto_srcrev.sh. 
	d) pushAllRecipes.sh (this)
	It does not check that each recipe's SRCREV is already on the kernel's origin; I can add that check if you want it.


releaseKernelsAndRecipes.sh [-n=dry-run -y=don't ask(except problems)]  = merge sequence of:
 commitChangesList.sh 
 pushAllKernels.sh  
 update_yocto_srcrev.sh.
 pushAllRecipes.sh 

