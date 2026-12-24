#!/bin/sh
set -eu

self_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

"$self_dir/java-extraction/run-case.sh" basic_arithmetic
"$self_dir/java-extraction/run-case.sh" list_reverse
"$self_dir/java-extraction/run-case.sh" match_failure
"$self_dir/java-extraction/run-case.sh" match_default
"$self_dir/java-extraction/run-case.sh" absurd_match
"$self_dir/java-extraction/run-case.sh" axiom
"$self_dir/java-extraction/run-case.sh" mldummy
"$self_dir/java-extraction/run-case.sh" local_fix
"$self_dir/java-extraction/run-case.sh" local_fix_arg_cast
"$self_dir/java-extraction/run-case.sh" local_fix_object_target
"$self_dir/java-extraction/run-case.sh" local_mutual_fix
"$self_dir/java-extraction/run-case.sh" fix0
"$self_dir/java-extraction/run-case.sh" poly_list
"$self_dir/java-extraction/run-case.sh" poly_head
"$self_dir/java-extraction/run-case.sh" poly_receiver
"$self_dir/java-extraction/run-case.sh" type_alias
"$self_dir/java-extraction/run-case.sh" type_alias_noexpand
"$self_dir/java-extraction/run-case.sh" corelib_list
"$self_dir/java-extraction/run-case.sh" record
"$self_dir/java-extraction/run-case.sh" type_custom
"$self_dir/java-extraction/run-case.sh" lang_shadow
"$self_dir/java-extraction/run-case.sh" module_alias
"$self_dir/java-extraction/run-case.sh" module_alias_direct
"$self_dir/java-extraction/run-case.sh" module_alias_module
"$self_dir/java-extraction/run-case.sh" prime_names
"$self_dir/java-extraction/run-case.sh" magic_arg
"$self_dir/java-extraction/run-case.sh" lambda_object_target
"$self_dir/java-extraction/run-case.sh" magic_cons
"$self_dir/java-extraction/run-case.sh" magic_apply
"$self_dir/java-extraction/run-case.sh" magic_let
"$self_dir/java-extraction/run-case.sh" magic_fix_arg
"$self_dir/java-extraction/run-case.sh" mono_branch_lam
"$self_dir/java-extraction/run-case.sh" singleton
"$self_dir/java-extraction/run-case.sh" let_runout
"$self_dir/java-extraction/run-case.sh" case_clash
"$self_dir/java-extraction/run-case.sh" cons_fun_field
"$self_dir/java-extraction/run-case.sh" tail_dfix
"$self_dir/java-extraction/run-case.sh" tail_local_fix
"$self_dir/java-extraction/run-case.sh" coinductive
"$self_dir/java-extraction/run-case.sh" logical_mutual
