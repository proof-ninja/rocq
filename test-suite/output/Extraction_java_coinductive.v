From Corelib Require Extraction.

Extraction Language Java.

Inductive nat := O | S (n : nat).

CoInductive stream := Cons (hd : nat) (tl : stream).

Definition hd (s : stream) : nat := match s with Cons h _ => h end.

CoFixpoint from (n : nat) : stream := Cons n (from (S n)).

(* Declaring and matching are supported. *)
Extraction stream.
Extraction hd.

(* Building a value is not, be it infinite, finite or partially applied. *)
Fail Extraction from.
Definition finite (s : stream) : stream := Cons O s.
Fail Extraction finite.
Definition partial : stream -> stream := Cons O.
Fail Extraction partial.

(* Neither is it when the constructor is reached through a module alias. *)
Module A.
CoInductive t := C (n : nat) (next : t).
End A.
Module B := A.
CoFixpoint loop (n : nat) : B.t := B.C n (loop n).
Fail Recursive Extraction loop.

(* A constant realized by hand does not have its body printed. *)
Extract Constant from => "Driver.from".
Extraction from.
