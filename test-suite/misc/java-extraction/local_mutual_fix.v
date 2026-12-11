Require Corelib.extraction.Extraction.

Extraction Language Java.
Set Extraction Output Directory "misc/java-extraction/_generated/local_mutual_fix".

Inductive nat := O : nat | S : nat -> nat.
Inductive bool := true : bool | false : bool.

Fixpoint add (n m : nat) : nat := match n with O => m | S p => S (add p m) end.

(* Applies its argument, so that a member is passed unapplied. *)
Definition app (p : nat -> bool) (x : nat) : bool := p x.
Extraction NoInline app.

(* Section variables turn mutual [Fixpoint]s into local mutual fixes:
   [even] is [fun b => fix even ... with odd ... for even], and [odd] the
   same fix for [odd]. *)
Section Parity.
  Variable b : bool.

  Fixpoint even (n : nat) : bool :=
    match n with O => b | S m => odd m end
  with odd (n : nat) : bool :=
    match n with O => match b with true => false | false => true end
            | S m => even m end.
End Parity.

(* Three members of different types and arities. [f] has a self tail call;
   [g] matches on the result of a call to [f]; [h] passes [g] unapplied; the
   partners are called under match binders. *)
Section Three.
  Variable k : nat.

  Fixpoint f (n acc : nat) : nat :=
    match n with
    | O => add k acc
    | S m => match g m with true => f m (S acc) | false => h true m acc end
    end
  with g (n : nat) : bool :=
    match n with
    | O => true
    | S m => match f m O with O => false | S O => true | S (S p) => even true p end
    end
  with h (c : bool) (n acc : nat) : nat :=
    match n with
    | O => acc
    | S m => match c with
             | true => f m (S (S acc))
             | false => match app g m with true => h c m (S acc) | false => h c m acc end
             end
    end.
End Three.

(* Four members, with free variables at two depths: [x] and [y] bound by
   lambdas, [z] by a [let]. Selecting the first and the last member. *)
Definition four (x y : nat) : nat -> nat :=
  let z := add x y in
  fix a (n : nat) : nat := match n with O => z | S m => b m end
  with b (n : nat) : nat := match n with O => x | S m => add y (c m) end
  with c (n : nat) : nat := match n with O => y | S m => d m z end
  with d (n r : nat) : nat :=
    match n with O => add r z | S m => match a m with O => b m | S _ => add r (c m) end end
  for a.

Definition four_d (x y : nat) : nat -> nat -> nat :=
  let z := add x y in
  fix a (n : nat) : nat := match n with O => z | S m => b m end
  with b (n : nat) : nat := match n with O => x | S m => add y (c m) end
  with c (n : nat) : nat := match n with O => y | S m => d m z end
  with d (n r : nat) : nat :=
    match n with O => add r z | S m => match a m with O => b m | S _ => add r (c m) end end
  for d.

(* A local mutual fix in the body of a top-level mutual fixpoint. *)
Fixpoint top1 (n : nat) : nat :=
  match n with
  | O => O
  | S m =>
      (fix p (k : nat) : nat := match k with O => top2 m | S j => q j end
       with q (k : nat) : nat := match k with O => m | S j => p j end
       for q) m
  end
with top2 (n : nat) : nat := match n with O => S O | S m => top1 m end.

(* A [let] of a partner call is substituted at each use of the variable,
   which makes the running time exponential in the recursion depth (see the
   comment on local mutual fixes in java.ml). *)
Section Lets.
  Variable k : nat.

  Fixpoint lf (n : nat) : nat :=
    match n with O => k | S m => let r := lg m in add r (add r r) end
  with lg (n : nat) : nat :=
    match n with O => S k | S m => let r := lf m in add r r end.
End Lets.

(* The rewriting warns about such a [let]. *)
Set Warnings "+extraction-java-mutual-fix-let".
Fail Extraction lf.
Set Warnings "extraction-java-mutual-fix-let".

(* A polymorphic group. *)
Inductive list (A : Type) := nil : list A | cons : A -> list A -> list A.
Arguments nil {A}.
Arguments cons {A}.

Section Alternate.
  Variable A : Type.

  Fixpoint evens (l : list A) : list A :=
    match l with nil => nil | cons x t => cons x (odds t) end
  with odds (l : list A) : list A :=
    match l with nil => nil | cons _ t => evens t end.
End Alternate.

Fixpoint sum (l : list nat) : nat := match l with nil => O | cons x t => add x (sum t) end.
Fixpoint upto (n : nat) : list nat := match n with O => nil | S m => cons n (upto m) end.
Definition sum_evens (n : nat) : nat := sum (evens nat (upto n)).
Definition sum_odds (n : nat) : nat := sum (odds nat (upto n)).

(* A local mutual fix in a member of another, calling the outer members and
   using the outer variable. *)
Definition nest (x : nat) : nat -> nat :=
  fix a (n : nat) : nat :=
    match n with
    | O => x
    | S m => (fix c (k : nat) : nat := match k with O => b m | S j => d j end
              with d (k : nat) : nat := match k with O => add x (a m) | S j => c j end
              for c) m
    end
  with b (n : nat) : nat := match n with O => S x | S m => a m end
  for a.

(* A custom constant whose body is a group too large to rewrite: the body
   is not printed, so it is not rewritten either. *)
Definition five (x : nat) : nat -> nat :=
  fix a (n : nat) : nat := match n with O => x | S m => add (b m) (add (c m) (add (d m) (e m))) end
  with b (n : nat) : nat := match n with O => x | S m => add (a m) (add (c m) (add (d m) (e m))) end
  with c (n : nat) : nat := match n with O => x | S m => add (a m) (add (b m) (add (d m) (e m))) end
  with d (n : nat) : nat := match n with O => x | S m => add (a m) (add (b m) (add (c m) (e m))) end
  with e (n : nat) : nat := match n with O => x | S m => add (a m) (add (b m) (add (c m) (d m))) end
  for a.

(* Printed, it is too large: the rewriting gives up. *)
Fail Extraction five.

Extract Constant five => "x -> n -> x".

Extraction "java_local_mutual_fix.java" even odd f g h four four_d top1 top2
  lf lg sum_evens sum_odds nest five.
