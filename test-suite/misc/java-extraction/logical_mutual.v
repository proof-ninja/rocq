(* Mutual blocks whose first type is logical: the types after it must still
   be declared. *)

Require Corelib.extraction.Extraction.

Extraction Language Java.
Set Extraction Output Directory "misc/java-extraction/_generated/logical_mutual".

Inductive nat : Set :=
| O : nat
| S : nat -> nat.

Inductive ind_prop : Prop :=
| IP : ind_prop -> ind_prop
with ind_set : Set :=
| INil : ind_set
| ICons : nat -> ind_set -> ind_set.

Definition ind_head (x : ind_set) : nat :=
  match x with INil => O | ICons n _ => n end.

CoInductive coind_prop : Prop :=
| CP : coind_prop -> coind_prop
with coind_set : Set :=
| CNil : coind_set
| CCons : nat -> coind_set -> coind_set.

Definition coind_head (x : coind_set) : nat :=
  match x with CNil => O | CCons n _ => n end.

Extraction "java_logical_mutual.java" ind_head coind_head.
