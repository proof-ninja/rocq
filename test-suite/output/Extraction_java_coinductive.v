From Corelib Require Extraction.

Extraction Language Java.

(* Building a value of a coinductive type is rejected (#69): the Java
   code is eager, so a cofix would loop. *)
Inductive nat := O | S (n : nat).
CoInductive stream := Cons (hd : nat) (tl : stream).

CoFixpoint from (n : nat) : stream := Cons n (from (S n)).
Fail Extraction from.

(* Partial application: the constructor is eta-expanded. *)
Definition push0 : stream -> stream := Cons O.
Fail Extraction push0.

(* A custom coinductive is left to the user's code. *)
CoInductive cstream := CCons (hd : nat) (tl : cstream).
Extract Inductive cstream => "MyStream" ["MyStream.cons"].
Definition cpush (n : nat) (s : cstream) : cstream := CCons n s.
Extraction cpush.

(* So is a custom type after the first of a mutual block. *)
CoInductive ping := Ping (n : nat) (p : pong) with pong := Pong (q : ping).
Extract Inductive pong => "MyPong" ["MyPong.mk"].
Definition mkpong (p : ping) : pong := Pong p.
Extraction mkpong.

(* The error can name a constructor hidden by a signature. *)
Module Type SIG. Parameter t : Type. Parameter push : nat -> t -> t. End SIG.
Module M : SIG.
  CoInductive hidden := HCons (hd : nat) (tl : hidden).
  Definition t := hidden.
  Definition push (n : nat) (s : t) : t := HCons n s.
End M.
Fail Recursive Extraction M.push.
