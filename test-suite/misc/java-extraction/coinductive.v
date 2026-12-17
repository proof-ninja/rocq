Require Corelib.extraction.Extraction.

Extraction Language Java.
Set Extraction Output Directory "misc/java-extraction/_generated/coinductive".

(* Coinductive types (#69): the declaration and matches print like an
   inductive's, but building a value is rejected, since the eager Java
   code could build an infinite value forever. Values come from the
   driver, as CompCert's interpreter receives its [world]. *)

Inductive nat := O | S (n : nat).

CoInductive stream := Cons (hd : nat) (tl : stream).

Definition hd (s : stream) : nat := match s with Cons h _ => h end.

Fixpoint nth (n : nat) (s : stream) : nat :=
  match s with
  | Cons h t => match n with O => h | S m => nth m t end
  end.

(* Polymorphic, with the type argument flowing into a field. *)
CoInductive cstream (A : Type) := CCons (h : A) (t : cstream A).
Arguments CCons {A}.

Definition chd2 {A} (s : cstream A) : A :=
  match s with CCons _ t => match t with CCons h _ => h end end.

Definition chd2_nat (s : cstream nat) : nat := chd2 s.

Inductive option (A : Type) := None | Some (a : A).
Arguments None {A}.
Arguments Some {A}.

(* A [world]-like type: the rest of the structure hides behind a
   function field, so the driver can build it eagerly. *)
CoInductive world := World (next : nat -> option world) (out : nat).

Definition out (w : world) : nat := match w with World _ o => o end.

Fixpoint walk (inputs : nat) (w : world) : option nat :=
  match w with
  | World next o =>
      match inputs with
      | O => Some o
      | S k => match next k with None => None | Some w' => walk k w' end
      end
  end.

(* A one-constructor, one-field coinductive is not a singleton. *)
CoInductive wrap : Type := Wrap (unwrap : wrap).

Definition rewrap (w : wrap) : wrap := match w with Wrap w' => w' end.

(* Mutual coinductives. *)
CoInductive ping := Ping (n : nat) (p : pong)
with pong := Pong (q : ping).

Definition ping_n (p : ping) : nat :=
  match p with Ping _ q => match q with Pong p' => match p' with Ping n _ => n end end end.

(* A record with primitive projections. *)
Set Primitive Projections.
CoInductive pstream := { phd : nat; ptl : pstream }.
Unset Primitive Projections.

Definition phd2 (s : pstream) : nat := phd (ptl s).

Extraction "java_coinductive.java" hd nth chd2_nat out walk rewrap ping_n phd2.

(* Building a value is an error: by a cofix, ... *)
CoFixpoint from (n : nat) : stream := Cons n (from (S n)).
Fail Extraction from.

(* ... by a finite construction, ... *)
Definition push (n : nat) (s : stream) : stream := Cons n s.
Fail Extraction push.

(* ... or by a partial application. *)
Definition push0 : stream -> stream := Cons O.
Fail Extraction push0.

Definition still (n : nat) : world := World (fun _ => None) n.
Fail Extraction still.
