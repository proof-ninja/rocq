(* Coinductive types are declared and matched like inductive ones; building
   their values is rejected, see output/Extraction_java_coinductive.v. *)

Require Corelib.extraction.Extraction.

Extraction Language Java.
Set Extraction Output Directory "misc/java-extraction/_generated/coinductive".

Inductive nat : Set :=
| O : nat
| S : nat -> nat.

Inductive option (A : Type) : Type :=
| None : option A
| Some : A -> option A.

Arguments None {A}.
Arguments Some {A} _.

(* Like [world] in CompCert's Determinism.v: the next value is behind a
   function field, so that the driver can build it eagerly. *)
CoInductive world : Type :=
| World : (nat -> option world) -> nat -> world.

Definition next (w : world) (n : nat) : option world :=
  match w with World step _ => step n end.

Definition tag (w : world) : nat := match w with World _ t => t end.

Fixpoint run (n : nat) (w : world) : option world :=
  match n with
  | O => Some w
  | S m => match next w n with
           | None => None
           | Some w' => run m w'
           end
  end.

(* Directly recursive, with a type parameter. *)
CoInductive stream (A : Type) : Type :=
| Cons : A -> stream A -> stream A.

Definition hd {A : Type} (s : stream A) : A :=
  match s with Cons _ x _ => x end.

Definition hd_nat (s : stream nat) : nat := S (hd s).

(* Mutual, with a second constructor. *)
CoInductive even_list : Type :=
| ENil : even_list
| ECons : nat -> odd_list -> even_list
with odd_list : Type :=
| OCons : nat -> even_list -> odd_list.

Definition second (l : even_list) : nat :=
  match l with
  | ENil => O
  | ECons _ (OCons n _) => n
  end.

(* A single field: never unwrapped, unlike an inductive type. *)
CoInductive box : Type := Box : nat -> box.

Definition unbox (b : box) : nat := match b with Box n => n end.

Extraction "java_coinductive.java" run tag hd_nat second unbox.
