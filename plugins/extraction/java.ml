(************************************************************************)
(*         ymoymoon         *)
(************************************************************************)

(*s Production of Java syntax. *)

open Pp
open CErrors
open Util
open Names
open Table
open Miniml
open Mlutil
open Common

(*s Java renaming issues. *)
let keywords =
  List.fold_right (fun s -> Id.Set.add (Id.of_string s))
    [ "abstract"; "continue"; "for"; "new"; "switch";
    "assert"; "default"; "if"; "package"; "synchronized";
    "boolean"; "do"; "goto"; "private"; "this";
    "break";  "double"; "implements"; "protected"; "throw";
    "byte"; "else"; "import"; "public"; "throws";
    "case"; "enum"; "instanceof"; "return"; "transient";
    "catch"; "extends"; "int"; "short"; "try";
    "char"; "final"; "interface"; "static"; "void";
    "class"; "finally"; "long"; "strictfp"; "volatile";
    "const"; "float"; "native"; "super"; "while"; "_";
    (* not keywords, but JLS 3.8 excludes BooleanLiteral and NullLiteral
       from Identifier as well *)
    "true"; "false"; "null";
    (* not Java keywords, but names of the generated wrapper class's helpers:
       reserve them so extracted identifiers get renamed instead of clashing *)
    "let"; "error"; "__"; "__dummy";
    (* java.lang/java.util types the preamble and generated code reference by
       simple name: a nested class with one of these names would shadow them
       throughout the wrapper class (e.g. Stdlib's string constructor [String]
       breaking [error(String msg)]), so reserve them as well *)
    "String"; "Object"; "Function"; "RuntimeException"; "SuppressWarnings" ]
    Id.Set.empty

let is_java_ident_start c =
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c = '_' || c = '$'

let is_java_ident_part c = is_java_ident_start c || (c >= '0' && c <= '9')

(* JLS 3.8 defines a class name as a TypeIdentifier: an Identifier that is not
   one of these five contextual keywords. They are deliberately kept out of
   [keywords], which governs all extracted identifiers: they are perfectly
   legal as variable or method names, and only forbidden as type names. *)
let restricted_type_identifiers =
  List.fold_right (fun s -> Id.Set.add (Id.of_string s))
    [ "permits"; "record"; "sealed"; "var"; "yield" ]
    Id.Set.empty

let java_class_name id =
  let s = Id.to_string id in
  let valid =
    not (String.is_empty s)
    && is_java_ident_start s.[0]
    && String.for_all is_java_ident_part s
    && not (Id.Set.mem id keywords)
    && not (Id.Set.mem id restricted_type_identifiers)
  in
  if not valid then
    user_err Pp.(str "Extraction: " ++ Id.print id ++
                 str " cannot be used as a Java class name; \
                      choose a different output file name.");
  s

let pp_comment s = str "// " ++ s ++ fnl ()
let pp_header_comment = function
  | None -> mt ()
  | Some com -> pp_comment com ++ fnl () ++ fnl ()

let preamble _ _ comment _ _ =
  pp_header_comment comment ++
  str "import java.util.function.Function;" ++ fnl() ++ fnl()

let comma = fun _ -> str ", "
let paren = pp_par true

(* Prints [s] as a Java string literal. [Pp.qs] escapes for OCaml, whose
   conventions differ from Java's (e.g. decimal [\255] escapes).
   Note: [\uXXXX] escapes are translated before Java lexes the file (JLS 3.3),
   so line terminators, quotes and backslashes must be handled by the explicit
   cases below and never reach the [\u] fallback. *)
let pp_java_string s =
  let buf = Buffer.create (String.length s + 2) in
  Buffer.add_char buf '"';
  String.iter (fun c -> match c with
    | '"'  -> Buffer.add_string buf {|\"|}
    | '\\' -> Buffer.add_string buf {|\\|}
    | '\n' -> Buffer.add_string buf {|\n|}
    | '\r' -> Buffer.add_string buf {|\r|}
    | '\t' -> Buffer.add_string buf {|\t|}
    | c when Char.code c < 0x20 ->
        Buffer.add_string buf (Printf.sprintf {|\u%04x|} (Char.code c))
    | c -> Buffer.add_char buf c) s;
  Buffer.add_char buf '"';
  str (Buffer.contents buf)


let pp_global table k r =
  if is_inline_custom r then str (find_custom r)
  else str (Common.pp_global table k r)

(* A type reference with a custom extraction prints the custom string, not
   the name: Java cannot declare a type alias, so [Extract Constant] on a
   type produces no declaration the name could refer to — inlined or not,
   the string IS the type. As in the other backends, writing a string that
   is valid in the chosen extraction language is the user's responsibility. *)
let pp_type_global table r =
  if is_custom r then str (find_custom r)
  else str (Common.pp_global table Type r)

let pr_id id =
  str @@ String.map (fun c -> if c == '\'' then '$' else c) (Id.to_string id)

let pp_type table t =
  let rec pp_rec = function
    | Tmeta _ | Tvar' _ | Taxiom -> assert false
    (* Type variables are uniformly erased to [Object]: an ML type variable
       is parametric, so its runtime representative can be any reference
       type, and [Object] is the weakest valid Java type. Casts back to
       concrete types are inserted at use sites by the printer. *)
    | Tvar _ -> str "Object"
    | Tglob (r,[]) -> pp_type_global table r
    | Tglob (gr,l)
        when not (keep_singleton ()) && Rocqlib.check_ref sig_type_name gr.glob ->
        pp_tuple pp_rec l
    (* Erasure makes every generated class non-generic, so a type
       application prints as the bare class name. *)
    | Tglob (r,_) -> pp_type_global table r
    | Tarr (t1,t2) ->
        str "Function<" ++ pp_rec t1 ++ str ", " ++ pp_rec t2++ str ">"
    (* Both stand for "no informative type here". *)
    | Tdummy _ -> str "Object"
    | Tunknown -> str "Object"
  in
  hov 0 (pp_rec t)

let pp_app st args = 
  let rec pp_rec args = match args with
    | [] -> str ""
    | h::t  -> hov 0 (str ".apply" ++ paren h ++ pp_rec t)
  in
  st ++ pp_rec args

let pp_abst st idlist = match idlist with (* may need cast, "(Function<S, T>)(x -> e)" *)
  | [] -> assert false
  | _ -> (prlist_with_sep (fun _ -> str " -> ") pr_id idlist) ++ str " ->" 
    ++ spc () ++ st ++ fnl()

let pp_letin x def body = (* let(def, x -> body), where [let] is a defined function *)
  hv 0 (hv 0 (str "let" ++ paren (def ++ str ", " ++ x ++ str " ->" ++ spc() ++ hov 0 body)))

let get_ind r = let open GlobRef in match r.glob with
  | IndRef _ -> r
  | ConstructRef (ind,_) -> { glob = IndRef ind; inst = r.inst }
  | _ -> assert false

(* A constructor class is nested in the class of its inductive type, so outside
   of it the constructor is referred to as [<type>.<constructor>]. Only
   [Extract Inductive] makes a constructor custom, and it makes its inductive
   type custom too. *)
let pp_cons_class table r =
  let ind = get_ind r in
  if is_custom ind then pp_global table Cons r
  else pp_global table Type ind ++ str "." ++ pp_global table Cons r

(* The class of a constructor pattern, and the base name of its fields *)
let pp_gen_pat table = function
  | Pusual r -> pp_cons_class table r, pp_global_name table Cons r
  | Pcons _ -> user_err Pp.(str "Cannot handle deep patterns in Java yet.")
  | Ptuple _ -> user_err Pp.(str "Cannot handle tuple patterns in Java yet.")
  | Pwild | Prel _ -> assert false (* catch-all: handled in pp_pat_branches *)

(*s Local mutual fixes.

    A local fix has no type of its own: [fixK] is typed by javac's inference
    at each use. A local mutual fix is therefore rewritten into nested single
    fixes before printing, so that each member is again a [fixK] typed where
    it is used. The members other than the selected one are eliminated one
    at a time: eliminating [f_j] substitutes [fix f_j. d_j] for [f_j] in the
    bodies of the other members, which leaves a mutual fix of one member
    less. This is Bekić's theorem (the "Bekić lemma"), which turns a
    simultaneous fixpoint into nested ones with the same least fixpoint,
    and which gives both the correctness of the rewriting and its cost.
    The body of [f_j] is thus copied at each of its uses in the other
    members' bodies. With two members, the size grows by the partner's body
    for each of its uses (CompCert's [Cexec.step_expr] has two members, and
    three uses of [step_exprlist]). With more, the copies contain copies:
    when all members call each other, the size grows doubly exponentially
    in the number of members. The rewriting therefore gives up with an
    error once the group grows past [mutual_fix_growth] times its size
    before the rewriting (after its inner groups have been rewritten).
    Whether a group passes depends on how often its members call each
    other, not on their number: three members that all call each other
    pass and four do not, and two members fail when one calls a partner
    much larger than itself ten times or so. The limit is per group: nested
    groups, each within it, may still multiply their growths.

    The rewriting has costs beyond size, as each call to another member is
    now an application of a local fix:
    - A [let] of such a call is substituted into its body, as for any
      applied fix head (see the [MLletin] case), so the call is evaluated
      once per use of the variable. Since the substituted call contains the
      partner's body, and with it the partner's own [let]s of calls back,
      the number of calls multiplies at each level of recursion: the
      running time becomes exponential in the recursion depth where it was
      linear (a single fix only re-evaluates its own applied fixes once per
      use, as its self calls are not applied fix heads). Such code is
      correct but slow, so the rewriting warns about these [let]s.
    - Such a call in a position whose target type the printer does not
      know (an argument of another member's call) infers its [fixK]
      result type as [Object] with no cast to type its self calls by
      (see [pp_typed_fix]), so their results are not cast back where
      they are used at a concrete type (#70).
    - The selected member's body contains a local fix, so the [Object]
      printing of a fix applied to [Object] arguments (#35) does not
      apply to it (see the [MLapp (MLfix ...)] case of [pp_expr_node]).
    - Calls between members are not loops: only self tail calls are (see
      "Self tail calls").

    In the bodies of [MLfix (_, ids, defs)] with [n] members, member [m] is
    [MLrel (n - m)] (see [push_vars] in [pp_fix]'s callers). *)

(* [subst_rels v d t] substitutes [v.(i-1)] for [Rel i] in [t] for
   [1 <= i <= Array.length v], and [Rel (i + d)] for the [Rel i] above. *)
let subst_rels v d t =
  let len = Array.length v in
  let rec subst n = function
    | MLrel i as a ->
        let i' = i - n in
        if i' < 1 then a
        else if i' <= len then ast_lift n v.(i' - 1)
        else MLrel (i + d)
    | a -> ast_map_lift subst n a
  in
  subst 0 t

(* Eliminates member [j] of the mutual fix [ids, defs] ([j <> i], the
   selected member), which yields the remaining members, with [i]'s new
   index. *)
let elim_fix_member i j ids defs =
  let n = Array.length ids in
  let idx m = if m < j then m else m - 1 in
  (* [fix f_j. d_j], under the binders of the remaining members: in [d_j],
     [f_j] is the fix's own [Rel 1], and member [m] is one binder further
     than in the remaining members' bodies. *)
  let fj =
    let v = Array.init n (fun r ->
      let m = n - (r + 1) in
      if Int.equal m j then MLrel 1 else MLrel (1 + (n - 1) - idx m))
    in
    MLfix (0, [|ids.(j)|], [|subst_rels v 0 defs.(j)|])
  in
  let v = Array.init n (fun r ->
    let m = n - (r + 1) in
    if Int.equal m j then fj else MLrel ((n - 1) - idx m))
  in
  let keep a = List.filteri (fun m _ -> not (Int.equal m j)) (Array.to_list a) in
  let defs' = List.map (subst_rels v (-1)) (keep defs) in
  idx i, Array.of_list (keep ids), Array.of_list defs'

let rec ast_nodes a =
  let n = ref 1 in
  ast_iter (fun b -> n := !n + ast_nodes b) a;
  !n

let mutual_fix_growth = 8

let warn_mutual_fix_let =
  CWarnings.create ~name:"extraction-java-mutual-fix-let"
    ~category:CWarnings.CoreCategories.extraction
    (fun id ->
      str "In the local mutually recursive definition of " ++ Id.print id ++
      str ", a let binds a call to another member;" ++ spc () ++
      strbrk "in Java it is evaluated again at each use of the variable, " ++
      strbrk "which may take time exponential in the recursion depth.")

(* Whether a [let] in the bodies [defs] of a mutual fix binds a call to a
   member other than [i], which the rewriting eliminates. *)
let lets_partner_call i defs =
  let n = Array.length defs in
  let rec is_call d = function
    | MLapp (f, _) -> is_head d f
    | MLmagic a -> is_call d a
    | _ -> false
  and is_head d = function
    | MLrel k -> k > d && k - d <= n && not (Int.equal (n - (k - d)) i)
    | MLapp (f, _) | MLmagic f -> is_head d f
    | _ -> false
  in
  let rec walk d = function
    | MLletin (_, a1, a2) -> is_call d a1 || walk d a1 || walk (d + 1) a2
    | MLlam (_, a) -> walk (d + 1) a
    | MLcase (_, a, pv) ->
        walk d a || Array.exists (fun (ids, _, t) -> walk (d + List.length ids) t) pv
    | MLfix (_, ids, defs) -> Array.exists (walk (d + Array.length ids)) defs
    | a ->
        let found = ref false in
        ast_iter (fun b -> if not !found && walk d b then found := true) a;
        !found
  in
  Array.exists (walk 0) defs

(* [table] decides the warning: the dry run that precedes the printing
   (phase [Pre]) does not warn, so that each warning is given once. *)
let elim_mutual_fix table a =
  let warn = match State.get_phase table with Impl -> true | Pre | Intf -> false in
  let rec elim_mutual_fix a =
    match ast_map elim_mutual_fix a with
    | MLfix (i, ids, defs) as fix when Array.length ids > 1 ->
        if warn && lets_partner_call i defs then warn_mutual_fix_let ids.(i);
        let limit = mutual_fix_growth * ast_nodes fix in
        let rec elim = function
          | MLfix (i, ids, defs) when Array.length ids > 1 ->
              let j = if Int.equal i 0 then 1 else 0 in
              let i', ids', defs' = elim_fix_member i j ids defs in
              let fix' = MLfix (i', ids', defs') in
              if ast_nodes fix' > limit then
                user_err Pp.(str "Cannot handle this local mutually recursive definition in Java yet: " ++
                  str "rewriting it into nested fixes makes it too large.")
              else elim fix'
          | a -> a
        in
        elim fix
    | a -> a
  in
  elim_mutual_fix a

let fix_arities = ref Int.Set.empty

let reset_fix_arities () =
  fix_arities := Int.Set.empty

let record_fix_arity k =
  fix_arities := Int.Set.add k !fix_arities

let rec is_fix_head = function
  | MLfix _ -> true
  | MLapp (f, _) -> is_fix_head f
  | MLmagic a -> is_fix_head a
  | _ -> false

(*s Self tail calls.

    A recursive function whose body calls itself in tail position runs in
    constant Java stack: its body is printed in "tail mode", where every
    tail position yields a [$StepN] — [$doneN(v)] for a result, and
    [$nextN(x1, ..., xN)] for a self call with exactly as many arguments as
    the function has lambdas — and a [$runN] loop in the preamble feeds the
    arguments of a [$NextN] back into the body. A top-level [Dfix] member is
    wrapped in [$loopN], a local fix printed with [$tfixN] instead of
    [fixK]; a self call elsewhere keeps recursing through the function as
    before. The body stays an expression, and the helpers are generic
    methods typed by their context like [fixK], since a local fix has no
    type annotation that a statement-level loop could declare. [$StepN]
    carries the argument types, so that javac checks the arguments of a
    [$nextN] against the parameters (and a lambda among them gets its
    target type). Helper names start with [$], which no extracted
    identifier does ([pr_id] only maps a non-initial ['] to [$]).

    Tail mode is entered at the lambdas of the function ([Armed], consumed
    by the [MLlam] case) and only flows into the branches of a match and
    the body of a [let]; [has_tail_call] decides whether a function gets
    the encoding by the same traversal, which is what keeps the decision
    and the printing in agreement: a body wrapped in a loop helper must be
    printed in tail mode. *)

type tail_self =
  | SelfGlob of global (* a top-level [Dfix] member *)
  | SelfRel of int     (* a local fix, as a de Bruijn index *)

type tail_ctx =
  | NoTail
  | Armed of tail_self      (* the lambdas of the function are next *)
  | Tail of tail_self * int (* a tail position of a body of this arity *)

let shift_self n = function
  | SelfRel k -> SelfRel (k + n)
  | SelfGlob _ as s -> s

let shift_tail n = function
  | Tail (s, k) -> Tail (shift_self n s, k)
  | t -> t

let is_self self f = match self, f with
  | SelfGlob r, MLglob r' -> GlobRef.CanOrd.equal r.glob r'.glob
  | SelfRel k, MLrel k' -> Int.equal k k'
  | _ -> false

let is_tail_call self k f args = is_self self f && Int.equal (List.length args) k

(* The branches a match prints: the constructor branches up to the first
   catch-all ([Pwild] or [Prel]), and that catch-all, which ends the
   conditional chain; later branches are unreachable. *)
let printed_branches pv =
  let is_catch_all (_,p,_) = match p with Pwild | Prel _ -> true | _ -> false in
  let rec split acc = function
    | [] -> List.rev acc, None
    | b :: _ when is_catch_all b -> List.rev acc, Some b
    | b :: rest -> split (b :: acc) rest
  in
  split [] (Array.to_list pv)

(* The body of [let id = a1 in a2] as printed: a fix head is substituted
   into the body instead of being bound (see the [MLletin] case), and the
   binder disappears with it. *)
let let_body a1 a2 =
  if is_fix_head a1 then `Subst (ast_subst a1 a2) else `Bind a2

(* Whether [a], the body of a function of arity [k] under its lambdas, has
   a tail call to [self] that tail mode would print as [$nextN]. *)
let rec has_tail_call self k = function
  | MLapp (f, args) -> is_tail_call self k f args
  | MLcase (_, _, pv) ->
      let tests, default = printed_branches pv in
      List.exists
        (fun (ids, _, t) -> has_tail_call (shift_self (List.length ids) self) k t)
        (tests @ Option.List.cons default [])
  | MLletin (_, a1, a2) ->
      (match let_body a1 a2 with
       | `Subst a -> has_tail_call self k a
       | `Bind a -> has_tail_call (shift_self 1 self) k a)
  | _ -> false

(* The arity of [def] when it is a function with a self tail call. *)
let tail_arity self def = match def with
  | MLlam _ ->
      let fl, body = collect_lams def in
      let k = List.length fl in
      if has_tail_call (shift_self k self) k body then Some k else None
  | _ -> None

let tail_arities = ref Int.Set.empty

let reset_tail_arities () =
  tail_arities := Int.Set.empty

let record_tail_arity k =
  tail_arities := Int.Set.add k !tail_arities

let pp_tail_helper k =
  let is = List.init k (fun i -> i + 1) in
  let cat sep f = String.concat sep (List.map f is) in
  let sp = Printf.sprintf in
  let tps = cat ", " (sp "A%d") ^ ", R" in
  let step = sp "$Step%d<%s>" k tps in
  let rec fn_type res i =
    if i > k then res else sp "Function<A%d, %s>" i (fn_type res (i + 1))
  in
  let body_ty = fn_type step 1 and fun_ty = fn_type "R" 1 in
  let params = cat ", " (fun i -> sp "A%d a%d" i i) in
  let args = cat ", " (sp "a%d") in
  let lines = [
    sp "static abstract class $Step%d<%s> {}" k tps;
    sp "static final class $Done%d<%s> extends %s {" k tps step;
    sp "  final R value;";
    sp "  $Done%d(R value) { this.value = value; }" k;
    "}";
    sp "static final class $Next%d<%s> extends %s {" k tps step;
    sp "  %s" (cat " " (fun i -> sp "final A%d a%d;" i i));
    sp "  $Next%d(%s) { %s }" k params (cat " " (fun i -> sp "this.a%d = a%d;" i i));
    "}";
    sp "static <%s> %s $done%d(R value) { return new $Done%d<>(value); }" tps step k k;
    sp "static <%s> %s $next%d(%s) { return new $Next%d<>(%s); }" tps step k params k args;
    sp "static <%s> R $run%d(%s body, %s) {" tps k body_ty params;
    "  while (true) {";
    sp "    %s s = body%s;" step (cat "" (sp ".apply(a%d)"));
    sp "    if (s instanceof $Next%d<%s> n) { %s }" k tps (cat " " (fun i -> sp "a%d = n.a%d;" i i));
    sp "    else return (($Done%d<%s>) s).value;" k tps;
    "  }";
    "}";
    (* The loop runs on method parameters: a lambda could not reassign the
       parameters it captures from enclosing lambdas. *)
    sp "static <%s> %s $loop%d(%s body) {" tps fun_ty k body_ty;
    sp "  return %s -> $run%d(body, %s);" (cat " -> " (sp "a%d")) k args;
    "}";
    sp "static <%s> R $tfix%d(Function<%s, %s> gen, %s) {" tps k fun_ty body_ty params;
    sp "  return $run%d(gen.apply(%s -> $tfix%d(gen, %s)), %s);"
      k (cat " -> " (sp "x%d")) k (cat ", " (sp "x%d")) args;
    "}";
  ] in
  prlist_strict (fun l -> str l ++ fnl ()) lines ++ fnl ()

let pp_fix_helper k =
  let tyvar i = str "A" ++ int i in
  let arg i = str "a" ++ int i in
  let xarg i = str "x" ++ int i in
  let rec fn_type i =
    if Int.equal i (k + 1) then str "R"
    else str "Function<" ++ tyvar i ++ str ", " ++ fn_type (i+1) ++ str ">"
  in
  let type_params =
    if Int.equal k 0 then str "<A1, R>"
    else str "<" ++ prlist_with_sep comma tyvar (List.init k (fun i -> i+1)) ++ str ", R>"
  in
  let apply_args prefix =
    prlist_strict (fun i -> str ".apply" ++ paren (prefix i)) (List.init k (fun i -> i+1))
  in
  if Int.equal k 0 then
    str "static <A1, R> Function<A1, R> fix0(Function<Function<A1, R>, Function<A1, R>> gen) {" ++ fnl() ++
    str "  return a1 -> fix1(gen, a1);" ++ fnl() ++
    str "}" ++ fnl2()
  else
    str "static " ++ type_params ++ spc() ++ str "R fix" ++ int k ++
    paren
      (str "Function<" ++ fn_type 1 ++ str ", " ++ fn_type 1 ++ str "> gen, " ++
       prlist_with_sep comma (fun i -> tyvar i ++ spc() ++ arg i) (List.init k (fun i -> i+1))) ++
    str " {" ++ fnl() ++
    str "  return gen.apply(" ++
    prlist_with_sep (fun () -> str " -> ") xarg (List.init k (fun i -> i+1)) ++
    str " -> fix" ++ int k ++ paren (str "gen, " ++ prlist_with_sep comma xarg (List.init k (fun i -> i+1))) ++
    str ")" ++ apply_args arg ++ str ";" ++ fnl() ++
    str "}" ++ fnl2()

(*s Printer-local type information for cast insertion.

    Erasure prints every [Tvar] as [Object], so a polymorphic result used at
    a concrete type needs a cast back ([(nat) ...]). We recover the types by
    a local propagation: declared types flow top-down (the [expected]
    argument of [pp_expr]), recoverable types flow bottom-up
    ([type_of_expr]), and a cast is emitted only where the erased forms
    disagree. This is checking, not inference: whenever information runs
    out we return [None] ("unknown"), which at worst omits a cast — javac
    then rejects the output instead of us emitting wrong code. On
    monomorphic code both sides always agree and the output is unchanged.

    Both maps are reset per [pp_struct] (same discipline as [fix_arities])
    and are filled as declarations are printed; declarations come in
    dependency order, so a use site always finds the types of the constants
    and inductives it refers to. *)

let const_types = ref Cmap_env.empty
let ind_sigs = ref Mindmap_env.empty
let type_aliases = ref Cmap_env.empty
let ind_aliases = ref Mindmap_env.empty

let reset_type_info () =
  const_types := Cmap_env.empty;
  ind_sigs := Mindmap_env.empty;
  type_aliases := Cmap_env.empty;
  ind_aliases := Mindmap_env.empty

let record_const_type r ty = match r.glob with
  | GlobRef.ConstRef c -> const_types := Cmap_env.add c ty !const_types
  | _ -> ()

let lookup_const_type r = match r.glob with
  | GlobRef.ConstRef c -> Cmap_env.find_opt c !const_types
  | _ -> None

(*s Type synonyms. Java has no type-alias feature, and wrapping the body
    in a class would change the runtime representation, so alias
    declarations are erased and every reference is expanded to the body.
    Two kinds of declaration are synonyms: a [Dtype] ([Definition t :=
    ...] at the type level), keyed by its constant, and a [Singleton]
    inductive (one constructor with one informative field, keyed by the
    inductive, the only type of its block), whose constructor and match
    the extraction core already erases at the term level, so that its
    values are the field's values. Bodies are recorded as [pp_decl] meets
    the declarations; declarations come in dependency order, so a
    reference always finds its alias. Both maps compare canonical names,
    like [const_types] and [ind_sigs], so a reference through a module
    alias finds the declaration too. *)

let record_type_alias r body = match r.glob with
  | GlobRef.ConstRef c -> type_aliases := Cmap_env.add c body !type_aliases
  | GlobRef.IndRef (kn, 0) -> ind_aliases := Mindmap_env.add kn body !ind_aliases
  | _ -> ()

let lookup_type_alias r = match r.glob with
  | GlobRef.ConstRef c -> Cmap_env.find_opt c !type_aliases
  | GlobRef.IndRef (kn, 0) -> Mindmap_env.find_opt kn !ind_aliases
  | _ -> None

(* Replaces every alias reference by its recorded body. The recursion
   terminates because an alias body only mentions aliases declared
   strictly earlier: a [Definition] cannot be recursive, and an inductive
   is only classified [Singleton] when its field does not mention the
   inductive itself. Deliberately independent of [Mlutil.type_expand],
   which [Unset Extraction TypeExpand] turns into the identity; in Java
   the expansion is a correctness requirement, not a readability
   optimization, so it must not be switched off. *)
let rec expand_aliases t = match t with
  | Tglob (r, args) ->
      (match lookup_type_alias r with
       | Some body -> expand_aliases (type_subst_list args body)
       | None -> Tglob (r, List.map expand_aliases args))
  | Tarr (a, b) -> Tarr (expand_aliases a, expand_aliases b)
  | Tmeta { contents = Some u; _ } -> expand_aliases u
  | Tvar _ | Tvar' _ | Tdummy _ | Tunknown | Tmeta _ | Taxiom -> t

(* Constructor field types may mention aliases declared earlier. *)
let expand_ind_aliases ind =
  { ind with ind_packets =
      Array.map
        (fun p ->
           { p with ip_types = Array.map (List.map expand_aliases) p.ip_types })
        ind.ind_packets }

(* All packets of a block share the same [MutInd.t], so this records a
   single binding, harmlessly re-added once per packet; iterating just
   avoids assuming the array is non-empty or where an [IndRef] sits. *)
let record_ind ind =
  Array.iter
    (fun p -> match p.ip_typename_ref.glob with
       | GlobRef.IndRef (kn, _) -> ind_sigs := Mindmap_env.add kn ind !ind_sigs
       | _ -> ())
    ind.ind_packets

(* Argument types of constructor [r], still over the inductive's own type
   variables; instantiate them with [type_subst_list] and the type
   arguments of the scrutinee/constructor annotation. *)
let constructor_arg_types r = match r.glob with
  | GlobRef.ConstructRef ((kn, i), j) ->
      (match Mindmap_env.find_opt kn !ind_sigs with
       | Some ind when i < Array.length ind.ind_packets ->
           let p = ind.ind_packets.(i) in
           if 1 <= j && j <= Array.length p.ip_types then Some p.ip_types.(j - 1)
           else None
       | _ -> None)
  | _ -> None

(* The erased view of a type: the shape [pp_type] prints. Two types with
   equal erasures print to the same Java type, so no cast is needed between
   them. [Tunknown] is the erased form of [Object]. *)
let rec erase_type = function
  | Tarr (a, b) -> Tarr (erase_type a, erase_type b)
  | Tglob (gr, l) when not (keep_singleton ()) && Rocqlib.check_ref sig_type_name gr.glob ->
      (match l with [t] -> erase_type t | _ -> Tunknown)
  | Tglob (r, _) -> Tglob (r, [])
  | Tmeta { contents = Some t; _ } -> erase_type t
  | Tvar _ | Tvar' _ | Tdummy _ | Tunknown | Tmeta _ | Taxiom -> Tunknown

let rec erased_type_eq t1 t2 = match t1, t2 with
  | Tarr (a1, b1), Tarr (a2, b2) -> erased_type_eq a1 a2 && erased_type_eq b1 b2
  | Tglob (r1, _), Tglob (r2, _) -> GlobRef.CanOrd.equal r1.glob r2.glob
  | Tunknown, Tunknown -> true
  | _ -> false

let erases_to_object t = match erase_type t with Tunknown -> true | _ -> false

(* Whether two types print to the same Java type, i.e. need no cast. *)
let erases_same t1 t2 = erased_type_eq (erase_type t1) (erase_type t2)

let rec strip_arrows t k =
  if Int.equal k 0 then Some t
  else match t with
    | Tarr (_, b) -> strip_arrows b (k - 1)
    | Tmeta { contents = Some t; _ } -> strip_arrows t k
    | _ -> None

(* Number of leading arrows in [t], capped at [k]. This matches the number
   of [Function] layers [pp_type] prints, hence the number of [.apply]
   calls that typecheck on a value of type [t] without a cast. *)
let rec arrows_upto t k =
  if Int.equal k 0 then 0
  else match t with
    | Tarr (_, b) -> 1 + arrows_upto b (k - 1)
    | Tmeta { contents = Some t; _ } -> arrows_upto t k
    | _ -> 0

(* A parameter type known to nobody but javac: the parameter of a local
   fix, whose type javac infers from the arguments. Its id is outside
   those of [Mlutil.new_meta] (counted from 1), and the printer never
   instantiates a meta, so it stays recognizable. It erases to [Object]
   like any unset meta, but [arg_types] and [peel_lams] report it as
   unknown ([None]), so that neither an argument nor a use of the
   parameter is cast on its account, and [pp_cast] does not compare it
   (see [pp_typed_fix]). Being a [Tmeta], it must not reach [pp_type],
   which rejects metas: a type that may contain it is printed through
   [erase_type], as [pp_cast] and [pp_lambda_target] do. *)
let inferred_param () = Tmeta { id = -1; contents = None }

let is_inferred_param = function
  | Tmeta { id = -1; contents = None } -> true
  | _ -> false

let known_param a = if is_inferred_param a then None else Some a

(* Expected types of the first [k] arguments of a function of type [t].
   Past the arrow chain the head is a type variable instantiated to a
   function, whose Java parameters are [Object] (see [apply_cast]): those
   entries are [Some Tunknown], not [None], so that a lambda placed there
   still learns that its position is [Object] (see the [MLlam] case). *)
let rec arg_types t k =
  if Int.equal k 0 then []
  else match t with
    | Tarr (a, b) -> known_param a :: arg_types b (k - 1)
    | Tmeta { contents = Some t; _ } -> arg_types t k
    | _ -> List.init k (fun _ -> Some Tunknown)

(* Peels [k] lambda-argument types off [t]; returns them outermost first,
   together with the type of the body. When [t] runs out of arrows before
   [k] does, the remaining parameters are still known to be Object-erased
   (that is all a value of type [t] can be once its arrow chain is spent),
   so they get [Some Tunknown] rather than [None]: unlike a true unknown,
   this lets [pp_cast] downstream cast a parameter back to a concrete type
   at its use site. The body's own type is left [None]. *)
let rec peel_lams t k =
  if Int.equal k 0 then [], Some t
  else match t with
    | Tarr (a, b) -> let ps, r = peel_lams b (k - 1) in known_param a :: ps, r
    | Tmeta { contents = Some t; _ } -> peel_lams t k
    | _ -> List.init k (fun _ -> Some Tunknown), None

(* [p1 -> ... -> pn -> r], with [Object] for an unknown parameter. *)
let fn_type_of param_tys r =
  List.fold_right (fun p acc -> Tarr (Option.default Tunknown p, acc)) param_tys r

let rec strip_magic = function
  | MLmagic a -> strip_magic a
  | a -> a

let is_bare_lambda a = match strip_magic a with
  | MLlam _ -> true
  | _ -> false

(* Counted the way the [MLlam] case does ([collect_lams] stops at an inner
   [MLmagic]), so a cast built from this arity agrees with the printer. *)
let lambda_arity a = List.length (fst (collect_lams (strip_magic a)))

(* Whether a lambda sits in tail position of [a]: [a] itself, the body of
   a [let], a branch of a match, through [MLmagic]. These are the
   positions [expected] reaches unchanged in [pp_expr]. *)
let rec has_tail_lambda = function
  | MLlam _ -> true
  | MLmagic a | MLletin (_, _, a) -> has_tail_lambda a
  | MLcase (_, _, pv) -> Array.exists (fun (_, _, t) -> has_tail_lambda t) pv
  | _ -> false

(* Bottom-up type of an expression, where recoverable. [tenv] parallels the
   de Bruijn context of [env]: its head is the type of [MLrel 1]. *)
let rec type_of_expr tenv = function
  | MLrel n -> (try List.nth tenv (n - 1) with Failure _ | Invalid_argument _ -> None)
  | MLglob r -> lookup_const_type r
  | MLcons (typ, _, _) -> Some (expand_aliases typ)
  | MLapp (f, args) ->
      (match type_of_expr tenv f with
       | Some ft ->
           (match strip_arrows ft (List.length args) with
            | Some t -> Some t
            (* The head's type runs out of arrows before the arguments do:
               [apply_cast] then bridges the remaining [.apply] calls and
               prints the result at [Object], so the value's static type is
               known to be [Object] (as for [peel_lams]), not unknown. A
               [let] binding this value needs that to cast the bound
               variable at its use sites. *)
            | None -> Some Tunknown)
       | None -> None)
  | MLletin (_, a1, a2) -> type_of_expr (let_bound_type tenv a1 :: tenv) a2
  (* Invisible in the Java output: [pp_expr]'s own [MLmagic] case forwards
     [expected] and [args] to [a], so the printed type is [a]'s. *)
  | MLmagic a -> type_of_expr tenv a
  | MLlam _ | MLcase _ | MLfix _ | MLexn _ | MLdummy _ | MLaxiom _
  | MLtuple _ | MLuint _ | MLfloat _ | MLstring _ | MLparray _ -> None

(* The type of a variable bound by [let] to [a1], as the [MLletin] case of
   [pp_expr] prints [a1]: a bare lambda at the function type of its cast,
   another value with a lambda in tail position at [Object]. *)
and let_bound_type tenv a1 =
  if is_bare_lambda a1 then
    let params = List.init (lambda_arity a1) (fun _ -> None) in
    Some (fn_type_of params Tunknown)
  else if has_tail_lambda a1 then Some Tunknown
  else type_of_expr tenv a1

(* The declared types of the [n] fields a branch pattern [p] binds, in
   field order, over the inductive's type variables: the static Java types
   of the field accesses. [None] when they are not known. *)
let pat_declared_types p n = match p with
  | Pusual r ->
      (match constructor_arg_types r with
       | Some tys when Int.equal (List.length tys) n -> Some tys
       | _ -> None)
  | _ -> None

(* The declared field types [decl] of a branch pattern instantiated at the
   type arguments of the scrutinee's type [typ], as [pp_one_pat] types the
   bound variables. *)
let inst_field_types typ decl = match decl, typ with
  | Some tys, Tglob (_, targs) -> Some (List.map (type_subst_list targs) tys)
  | _ -> None

(* The types of the [n] fields a branch pattern [p] of a match on [typ]
   binds, in field order. [None] when they are not known. *)
let pat_field_types typ p n = inst_field_types typ (pat_declared_types p n)

(* The types of the variables a branch [(ids, p, _)] of a match on [typ]
   binds, innermost first, as the printer types them. *)
let branch_tenv typ (ids, p, _) =
  let n = List.length ids in
  match p with
  | Prel _ when Int.equal n 1 -> [Some typ]
  | _ ->
      (match pat_field_types typ p n with
       | Some tys -> List.rev_map Option.make tys
       | None -> List.init n (fun _ -> None))

(* [type_of_expr], except that a match has the type all its branches
   (but those that raise) agree on, and so does a [let] of one. A local
   fix's argument read through an inlined accessor is such a match (see
   the [MLapp] case of [pp_expr]). *)
let rec static_type tenv a = match a with
  | MLcase (typ, _, pv) ->
      let typ = expand_aliases typ in
      let tys = Array.fold_right (fun (_, _, t as br) acc -> match t with
          | MLexn _ | MLaxiom _ -> acc
          | _ -> static_type (branch_tenv typ br @ tenv) t :: acc) pv []
      in
      (match tys with
       | Some t :: rest
         when List.for_all
                (function Some t' -> erases_same t t' | None -> false) rest ->
           Some t
       | _ -> None)
  | MLletin (_, a1, a2) ->
      let ty =
        if is_bare_lambda a1 || has_tail_lambda a1 then let_bound_type tenv a1
        else static_type tenv a1
      in
      static_type (ty :: tenv) a2
  | _ -> type_of_expr tenv a

(* Whether [a] contains a local fix anywhere. *)
let rec contains_fix a = match a with
  | MLfix _ -> true
  | _ ->
      (try ast_iter (fun b -> if contains_fix b then raise Exit) a; false
       with Exit -> true)

(* Whether a local fix [def] applied to [k] arguments at [expected] is
   printed typed (see [pp_typed_fix]): exactly applied, at a known
   position. An unknown position ([None]) does not qualify: javac may
   infer the result type there from a context the printer does not see. *)
let typed_fix expected def k =
  k > 0 && Int.equal (lambda_arity def) k && Option.has_some expected

(* [erases_same], except that an [inferred_param] in the actual type [a]
   (a local fix used as a value or partially applied, see
   [pp_typed_fix]) stands for whatever javac inferred, assumed to be the
   expected type: only the parts of [a] the printer knows are compared. *)
let rec erases_same_inferred a e = match a, e with
  | a, _ when is_inferred_param a -> true
  | Tmeta { contents = Some a; _ }, _ -> erases_same_inferred a e
  | _, Tmeta { contents = Some e; _ } -> erases_same_inferred a e
  | Tarr (a1, a2), Tarr (e1, e2) ->
      erases_same_inferred a1 e1 && erases_same_inferred a2 e2
  | _ -> erases_same a e

(* Wraps [pp] in a cast to [expected] when both types are known and their
   erased Java forms differ. An unknown side inserts no cast: guessing
   would sprinkle casts over monomorphic code (whose output must not
   change), and a missing cast at worst fails javac. When the actual type
   is known and is not [Object], the cast goes through [(Object)] first:
   a direct cast between two distinct parameterized types (e.g. two
   [Function] shapes) would be rejected as inconvertible. *)
let pp_cast table ~expected ~actual pp =
  match expected, actual with
  | None, _ | _, None -> pp
  | Some ety, Some aty ->
      if erases_to_object ety || erases_same_inferred aty ety then pp
      else
        let bridge =
          if erases_to_object aty then mt () else str "(Object) "
        in
        paren (paren (pp_type table (erase_type ety)) ++ str " " ++ bridge ++ pp)

(*s Lambdas at [Object].

    A Java lambda has no type of its own: it is typed by the target type of
    its position, and a position whose static type is [Object] offers none,
    so javac rejects a bare lambda there ("Object is not a functional
    interface"). Erasure produces such positions wherever a type variable
    stands: the parameter of a polymorphic function, a slot past the arrows
    of an over-applied polymorphic head, the field of a polymorphic
    constructor, and the value of [let] (whose type parameter javac infers
    from the value, which a lambda cannot drive). A cast to the function
    type supplies the target: [(Function<..., ...>) (x -> ...)].

    [expected] is [Object]-erased (or runs out of arrows) exactly at the
    first two kinds of position, so the [MLlam] case handles them itself.
    [let] passes [Some Tunknown] for a value with a lambda in tail
    position on purpose (see the [MLletin] case). A bare lambda in a
    constructor field is the exception: [MLcons] prints it at the
    instantiated field type (which types the body precisely) and
    supplies that type as the target itself, then bridges to the field's
    declared type where the two differ. *)

(* Printed erased, as [pp_cast] does: the type may still hold metas. *)
let pp_lambda_target table fn_ty lam =
  paren (paren (pp_type table (erase_type fn_ty)) ++ paren lam)

(* [tail] is the tail mode of the expression (see "Self tail calls"). A
   match or a [let] passes it on to its branches or its body, a self tail
   call becomes [$nextN], and every other expression in tail mode is a
   result, printed as usual inside [$doneN]. *)
let rec pp_expr ?(tail=NoTail) table env tenv expected args a =
  match tail, a with
  | NoTail, _ | Armed _, MLlam _ -> pp_expr_node ~tail table env tenv expected args a
  | Armed _, _ -> assert false
  | Tail (self, k), _ ->
      assert (List.is_empty args);
      (match a with
       | MLcase _ | MLletin _ -> pp_expr_node ~tail table env tenv expected args a
       | MLapp (f, args') when is_tail_call self k f args' ->
           pp_expr_node ~tail table env tenv expected args a
       | _ -> str "$done" ++ int k ++ paren (pp_expr table env tenv expected args a))

and pp_expr_node ?(tail=NoTail) table env tenv expected args =
  let apply st = pp_app st args in
  let apply_cast head_ty st =
    let n = List.length args in
    match head_ty with
    | None -> pp_app st args
    | Some t ->
        let avail = arrows_upto t n in
        if Int.equal avail n then
          pp_cast table ~expected ~actual:(strip_arrows t n) (pp_app st args)
        else
          (* The head's type runs out of arrows before the arguments do: it
             returns a type variable that is instantiated to a function.
             Erasure makes the receiver's static Java type [Object] there,
             so each remaining [.apply] must first cast it back to
             [Function<Object, Object>]. An outer cast alone cannot help:
             javac rejects the intermediate [.apply] before it. *)
          let head_args, rest_args = List.chop avail args in
          let runout_ty = match strip_arrows t avail with
            | Some ty -> ty
            | None -> assert false
          in
          let fn_object = pp_type table (Tarr (Tunknown, Tunknown)) in
          let recv, _ =
            List.fold_left
              (fun (recv, first) arg ->
                 let bridge =
                   if first && not (erases_to_object runout_ty)
                   then str "(Object) " else mt ()
                 in
                 let recv =
                   paren (paren fn_object ++ str " " ++ bridge ++ recv)
                 in
                 pp_app recv [arg], false)
              (pp_app st head_args, true) rest_args
          in
          pp_cast table ~expected ~actual:(Some Tunknown) recv
  in
  function
    | MLrel n as a ->
        let id = get_db_name n env in
        apply_cast (type_of_expr tenv a) (pr_id id)
    | MLapp (MLfix (0, ids, [|def|]), args')
      when List.is_empty args && Option.has_some expected
           && Int.equal (lambda_arity def) (List.length args')
           && not (contains_fix def)
           && List.for_all (fun a -> match static_type tenv a with
               | Some t -> erases_to_object t
               | None -> false) args' ->
        (* A local fix applied to all its parameters, all its arguments at
           [Object] (an inlined polymorphic accessor, an application
           returning a type variable). javac infers the [fixK] type
           arguments of the parameters as [Object] from them, while the
           body uses the parameters at concrete types, without a cast
           (#35). So the fix is put at [Object] as a whole (see "Lambdas at
           [Object]"): its parameters and its result are at [Object], the
           body casts them where it uses them at a concrete type, and the
           result is cast to the expected type. Typing the parameters
           concretely instead would be unsound: the fix has no type, and
           one of a dependent type may take values of other types on other
           iterations. With an argument of another type, javac's inference
           types its parameter, which putting it at [Object] would lose
           where the body uses it with no expected type, so such a fix is
           printed as any other. So is a fix whose body contains a local
           fix: put at [Object], its self calls return [Object] instead
           of the expected type, which an inner fix may consume uncast,
           as it does not know (see [pp_typed_fix]): returned from its
           body at a concrete position, or as an argument it infers a
           parameter type from; an inner fix applied to fewer or more
           arguments is not typed at all. Hence the guard on any inner
           fix, not only on those (see #70). *)
        let k = List.length args' in
        let fn_ty = fn_type_of (List.init k (fun _ -> None)) Tunknown in
        let stl = List.map (pp_expr table env tenv (Some Tunknown) []) args' in
        let ids',env' = push_vars (List.rev (Array.to_list ids)) env in
        pp_cast table ~expected ~actual:(Some Tunknown)
          (pp_fix ~fn_ty table env' (Some fn_ty :: tenv) 0
             (Array.of_list (List.rev ids'), [|def|]) stl)
    | MLapp (f,args') ->
        let arg_tys = match type_of_expr tenv f with
          | Some ft -> arg_types ft (List.length args')
          | None -> List.map (fun _ -> None) args'
        in
        let stl =
          List.map2 (fun a ety -> pp_expr table env tenv ety [] a) args' arg_tys
        in
        (match tail with
         | Tail (self, k) when is_tail_call self k f args' ->
             str "$next" ++ int k ++ paren (prlist_with_sep comma identity stl)
         | _ -> pp_expr table env tenv expected (stl @ args) f)
    | MLlam _ as a ->
        let fl,a' = collect_lams a in (* [fl] : arguments, [a'] : body *)
        (* [fl] lists binders innermost first; [peel_lams] returns argument
           types outermost first, hence the [List.rev] before pushing. An
           applied lambda (args <> []) is a redex whose type no longer
           matches [expected], so we give up on types there. *)
        let n = List.length fl in
        let param_tys, body_ty =
          match expected with
          | Some t when List.is_empty args -> peel_lams t n
          | _ -> List.init n (fun _ -> None), None
        in
        (* [expected] running out of arrows means the lambda sits at
           [Object] (see "Lambdas at [Object]" above): cast it to the
           function type [peel_lams] assumed, with [Object] as the result.
           The body is then printed at [Object] too, so a nested lambda
           behind an [MLmagic] (where [collect_lams] stopped) gets its own
           cast the same way. [pp_cast] adds the cast to [expected] when
           that is a different known type (a branch whose ML type disagrees
           with the match's). *)
        let needs_target = match expected with
          | Some t -> List.is_empty args && arrows_upto t n < n
          | None -> false
        in
        let body_ty = if needs_target then Some Tunknown else body_ty in
        let fl,env' = push_vars (List.map id_of_mlid fl) env in
        let tenv' = List.rev param_tys @ tenv in
        let body_tail = match tail with
          | Armed self -> Tail (shift_self n self, n)
          | _ -> NoTail
        in
        let lam =
          pp_abst (pp_expr ~tail:body_tail table env' tenv' body_ty [] a') (List.rev fl)
        in
        if needs_target then
          let fn_ty = fn_type_of param_tys Tunknown in
          pp_cast table ~expected ~actual:(Some fn_ty) (pp_lambda_target table fn_ty lam)
        else apply lam
    | MLletin (id,a1,a2) ->
        (* If [a1] is already an application of a fix (a computed value,
           not the bare recursive function) and the let-bound variable is
           used more than once below, this substitution duplicates the
           recursive computation itself — it will be re-executed once per
           use, not just re-printed as source text. *)
        (match let_body a1 a2 with
         | `Subst a -> pp_expr ~tail table env tenv expected args a
         | `Bind a2 ->
          let body_expected = if List.is_empty args then expected else None in
          (* A lambda value gets an [Object] target (so the [MLlam] case
             casts it) and the bound variable the function type of that
             cast, so that its applications cast their results. A value
             with a lambda further down in tail position (a match branch,
             a [let] body) gets the same target, so that every such lambda
             casts itself, but is then cast to [Object] as a whole and binds
             the variable at [Object]: the conditional's other operands
             need not be functions of that type (their Java types may
             differ after erasure, and under a dependent match they may be
             no function at all), and a variable at [Object] is cast to a
             function only where it is applied, which only happens to a
             function. *)
          let a1_ty = let_bound_type tenv a1 in
          let i,env' = push_vars [id_of_mlid id] env in
          let pp_id = pr_id (List.hd i)
          and pp_a1 =
            if is_bare_lambda a1 then pp_expr table env tenv (Some Tunknown) [] a1
            else if has_tail_lambda a1 then
              paren (str "(Object) " ++ pp_expr table env tenv (Some Tunknown) [] a1)
            else pp_expr table env tenv None [] a1
          and pp_a2 =
            pp_expr ~tail:(shift_tail 1 tail) table env' (a1_ty :: tenv) body_expected [] a2
          in
          hv 0 (apply (pp_letin pp_id pp_a1 pp_a2)))
    | MLglob r ->
        apply_cast (lookup_const_type r) (pp_global table Term r)
    | MLcons (typ,r,args') -> (* [r] : a name of a constructor *)
        assert (List.is_empty args);
        (* A coinductive value is printed like an inductive one, eagerly,
           so building one may not terminate (a [cofix] producing an
           infinite stream). Until laziness is implemented (memoised
           thunks, forced at the match), reject every construction: the
           declaration and matches are still printed, so code that only
           takes such values apart works on values built by hand. The
           extraction eta-expands constructors, so a partially applied
           one is an [MLcons] as well, and a guarded [cofix] body always
           contains one. A custom inductive ([Extract Inductive]) is left
           to the user's code. The kind is that of the whole mutual block,
           decided from its first type: a custom one makes the block
           [Standard], so the other types' constructions get through; a
           custom type after the first is excluded here. *)
        if is_coinductive (State.get_table table) r && not (is_custom (get_ind r)) then
          user_err Pp.(str "Cannot build values of a coinductive type in Java yet" ++
            spc () ++ str "(constructor " ++ str (Common.pp_global table Cons r) ++ str ").");
        (* The annotation's type arguments may mention aliases (e.g.
           [list natop]); they flow into field types via [type_subst_list]. *)
        let typ = expand_aliases typ in
        (* The declared field types (over the inductive's type variables:
           the static Java types of the fields) and their instantiation at
           the annotation's type arguments. *)
        let arg_tys = match constructor_arg_types r, typ with
          | Some tys, Tglob (_, targs) when Int.equal (List.length tys) (List.length args') ->
              List.map (fun ty -> Some ty, Some (type_subst_list targs ty)) tys
          | _ -> List.map (fun _ -> None, None) args'
        in
        (* An argument is printed at the declared field type, like an
           argument at a polymorphic parameter: a value whose type differs
           from it after erasure (a [Function<nat, nat>] for an [A -> A]
           field of type [Function<Object, Object>]) is bridged by the leaf
           cases, and a lambda in tail position (a match branch, a [let]
           body) finds the field as its target. This mirrors the cast on
           the field access in [pp_one_pat]. A bare lambda instead takes
           the instantiated type, which types its body precisely, as its
           target (see "Lambdas at [Object]"), and is then bridged to the
           declared type where the two differ; when the instantiated type
           has too few arrows, the [MLlam] case has already cast it. *)
        let pp_arg (a, (declared, inst)) =
          match declared, inst with
          | Some dty, Some ity when is_bare_lambda a ->
              let pp = pp_expr table env tenv inst [] a in
              let pp =
                if not (erases_same dty ity)
                   && arrows_upto ity (lambda_arity a) >= lambda_arity a
                then pp_lambda_target table ity pp
                else pp
              in
              pp_cast table ~expected:declared ~actual:inst pp
          | _ -> pp_expr table env tenv declared [] a
        in
        let cons = str "new " ++ pp_cons_class table r ++
          paren (prlist_with_sep comma pp_arg (List.combine args' arg_tys)) in
        let ind = get_ind r in
        let cons =
          if is_custom ind then cons
          else paren (paren (pp_global table Type ind) ++ spc () ++ cons)
        in
        pp_cast table ~expected ~actual:(Some typ) cons
    | MLtuple _ -> user_err Pp.(str "Cannot handle tuples in Java yet.")
    | MLcase (typ,t, pv) ->
        (* No cast around the conditional chain: each branch body receives
           the expected type and conforms on its own. *)
        (* Same as MLcons: expand aliases in the annotation's type
           arguments before they reach field types. *)
        let typ = expand_aliases typ in
        let branch_expected = if List.is_empty args then expected else None in
        apply (paren (pp_pat ~tail table env tenv typ branch_expected t pv))
    | MLfix (0, ids, [|def|])
      when typed_fix expected def (List.length args) ->
        pp_typed_fix table env tenv (Option.get expected) ids def args
    | MLfix (i,ids,defs) ->
        (* No cast: [fixK] is a generic method, target-typed by context. *)
        let ids',env' = push_vars (List.rev (Array.to_list ids)) env in
        let tenv' = List.map (fun _ -> None) (Array.to_list ids) @ tenv in
        pp_fix table env' tenv' i (Array.of_list (List.rev ids'),defs) args
    | MLexn s ->
        (* Applied arguments are dropped: [error] throws before any
           application could happen, and the surrounding context supplies the
           expected result type for the generic return. *)
        str "error" ++ paren (pp_java_string s)
    | MLdummy _ ->
        (* [__()] is a generic method, so each occurrence is target-typed by
           its context. Applied arguments are dropped, as in the OCaml
           backend: extracted code is pure, and self-application of the dummy
           only yields the dummy again, so skipping the arguments cannot
           change the result. (Emitting the application would not compile
           anyway: a receiver position is not a poly context.) *)
        str "__()"
    | MLmagic a ->
        (* [a]'s ML type disagrees with the context by construction, so the
           inner printer's own actual type triggers the cast to [expected]
           where one is needed. *)
        pp_expr table env tenv expected args a
    | MLaxiom s ->
        str "error" ++ paren (pp_java_string ("AXIOM TO BE REALIZED (" ^ s ^ ")"))
    | MLuint _ -> user_err Pp.(str "Cannot handle primitive integers in Java yet.")
    | MLfloat _ -> user_err Pp.(str "Cannot handle primitive floats in Java yet.")
    | MLstring _ -> user_err Pp.(str "Cannot handle primitive strings in Java yet.")
    | MLparray _ -> user_err Pp.(str "Cannot handle persistent arrays in Java yet.")

(* A local fix applied to all its parameters at a known expected type
   [res]. javac infers the result type of its [fixK] from that target
   alone ([gen] is an implicitly typed lambda, which does not take part
   in the inference): as [res], or as [Object] where [res] erases to it.
   A self call then returns that type, so the fix is typed
   [? -> ... -> ? -> res]: a self call's result is cast by [apply_cast]
   where its use site has another type, as at [Object] (#70). Such a cast
   goes to the type the use site has in ML, which the value has whatever
   the iteration.

   The body is printed at [res] only where [res] erases to [Object] (no
   cast is ever made to [Object]): there a local fix in tail position is
   typed the same way. At a concrete [res] the body is printed at [None]
   as before: [res] is the type of the first iteration's result, which a
   fix of dependent type does not keep, so casting the body's results to
   it would turn javac errors into runtime ClassCastExceptions. A self
   call of an enclosing fix in tail position there is thus not cast.

   The parameters are left to javac ([inferred_param]), uncast, for the
   same reason: typing them as the arguments javac infers them from
   would cast a self call's argument to the type of the first
   iteration's argument (see the [MLapp (MLfix ...)] case of
   [pp_expr_node]). A self call's result passed to a self call at
   [Object] thus still fails javac. *)
and pp_typed_fix table env tenv res ids def args =
  let fn_ty =
    List.fold_right (fun _ acc -> Tarr (inferred_param (), acc)) args res
  in
  let body_ty = if erases_to_object res then Some fn_ty else None in
  let ids',env' = push_vars (List.rev (Array.to_list ids)) env in
  pp_fix ?fn_ty:body_ty table env' (Some fn_ty :: tenv) 0
    (Array.of_list (List.rev ids'), [|def|]) args

and pp_fix ?fn_ty table env tenv i (ids,bl) args =
  (* Not reached for a mutual fix, which [elim_mutual_fix] has rewritten;
     kept as a guard should another printing path skip the rewriting. *)
  if not (Int.equal (Array.length ids) 1 && Int.equal (Array.length bl) 1
          && Int.equal i 0)
  then user_err Pp.(str "Cannot handle mutually recursive definitions in Java yet.");
  let k = List.length args in
  (* The fix itself is [MLrel 1] in its body. [$tfixN] takes exactly the
     arguments of the loop; a fix applied to fewer or more stays [fixK]. *)
  match tail_arity (SelfRel 1) bl.(0) with
  | Some n when Int.equal n k ->
      record_tail_arity k;
      str "$tfix" ++ int k ++
        paren
          (pr_id ids.(0) ++ str " -> " ++
           pp_expr ~tail:(Armed (SelfRel 1)) table env tenv fn_ty [] bl.(0) ++
           str ", " ++ prlist_with_sep comma identity args)
  | _ ->
      record_fix_arity k;
      str "fix" ++ int k ++
        paren
          (pr_id ids.(0) ++ str " -> " ++ pp_expr table env tenv fn_ty [] bl.(0) ++
           (match args with
            | [] -> mt ()
            | _ -> str ", " ++ prlist_with_sep comma identity args))

and pp_one_pat ~tail table env tenv typ expected exp (ids,p,t) =
  (* push_vars after List.rev_map makes the head of ids' correspond to
     de Bruijn 1 (= the last constructor argument). To match constructor
     field index j (0 = first argument) we use List.rev ids'. *)
  let n = List.length ids in
  let ids', env' = push_vars (List.rev_map id_of_mlid ids) env in
  let ids_field = List.rev ids' in
  let constr, field_base = pp_gen_pat table p in
  (* Declared field types (over the inductive's type variables — the static
     Java type of the field access) and their instantiation at the
     scrutinee's type arguments. Casting the field access in the [let]
     binding also types the bound variable, via [let]'s inference. *)
  let sig_tys = pat_declared_types p n in
  let inst_tys = inst_field_types typ sig_tys in
  let field_ty j = match inst_tys with
    | Some tys -> Some (List.nth tys j)
    | None -> None
  in
  let tenv' = List.rev (List.init n field_ty) @ tenv in
  let body = pp_expr ~tail:(shift_tail n tail) table env' tenv' expected [] t in
  let cast_exp = paren (paren constr ++ exp) in
  let wrapped = List.fold_right
    (fun j acc ->
      let id = List.nth ids_field j in
      (* A field bound to a dummy (unused) variable needs no binding: the body
         never refers to it, and emitting one would print the reserved Java
         identifier [_] (and collide if several fields are unused). *)
      if Id.equal id dummy_name then acc
      else
        let field = str (field_base ^ string_of_int j) in
        let var   = pr_id id in
        let declared = match sig_tys with
          | Some tys -> Some (List.nth tys j)
          | None -> None
        in
        let access =
          pp_cast table ~expected:(field_ty j) ~actual:declared
            (cast_exp ++ str "." ++ field)
        in
        pp_letin var access acc)
    (List.init n (fun j -> j))
    body
  in
  constr, wrapped

(* A top-level [Pwild] or [Prel] matches unconditionally, so it cannot (and
   need not) be tested with [instanceof]: its body is the default of the
   conditional chain. [Prel] additionally binds the scrutinee to a variable. *)
and pp_catch_all_pat ~scrut_ty ~tail table env tenv typ expected scrut (ids,p,t) =
  match p with
  | Pwild ->
      assert (List.is_empty ids);
      pp_expr ~tail table env tenv expected [] t
  | Prel _ ->
      let ids', env' = push_vars (List.rev_map id_of_mlid ids) env in
      let body = pp_expr ~tail:(shift_tail 1 tail) table env' (scrut_ty :: tenv) expected [] t in
      (match ids' with
       | [id] -> pp_letin (pr_id id) scrut body
       | _ -> assert false)
  | _ -> assert false

and pp_pat ~tail table env tenv typ expected t pv =
  (* A scrutinee is bound by [let], whose type parameter it alone
     determines: its target is [Object]. Only a scrutinee headed by a
     local fix is told so, for an exactly applied one to be typed (see
     [pp_typed_fix]); the value of any is at [Object], and so is a
     catch-all branch's variable bound to it. [scrut_ty] is that
     variable's type. *)
  let scrut_expected, scrut_ty =
    if is_fix_head t then Some Tunknown, Some Tunknown else None, Some typ
  in
  let exp = pp_expr table env tenv scrut_expected [] t in
  match t with
  | MLrel _ | MLglob _ ->
      (* already a simple value: safe and cheap to repeat in place *)
      pp_pat_branches ~scrut_ty ~tail table env tenv typ expected exp pv
  | _ ->
      (* bind the scrutinee once so a complex/effectful expression is not
         re-evaluated in every [instanceof] test and field access. The name is
         reserved in the avoid-set only (not the de Bruijn list) so the branch
         bodies keep their original de Bruijn indices. *)
      let db, avoid = env in
      let scrut_id = rename_id (Id.of_string "scrutinee") avoid in
      let env = (db, Id.Set.add scrut_id avoid) in
      let scrut = pr_id scrut_id in
      pp_letin scrut exp (pp_pat_branches ~scrut_ty ~tail table env tenv typ expected scrut pv)

(* Every constructor branch (including the last one) is guarded by an
   [instanceof] test; the chain ends with the first catch-all branch if any,
   otherwise with an explicit match-failure so that a value fitting no branch
   raises a clear error instead of an accidental ClassCastException. *)
and pp_pat_branches ~scrut_ty ~tail table env tenv typ expected scrut pv =
  let tests, default = printed_branches pv in
  let pp_default = match default with
    | Some b -> pp_catch_all_pat ~scrut_ty ~tail table env tenv typ expected scrut b
    | None -> str "error(\"non-exhaustive match\")"
  in
  prlist_strict
    (fun b ->
      let constr, body = pp_one_pat ~tail table env tenv typ expected scrut b in
      hv 2 (paren (scrut ++ str " instanceof " ++ constr) ++ str " ? " ++ body) ++ fnl() ++ str ": ")
    tests ++
  hv 2 pp_default

(* TODO : almost all of definitions below are from ocaml.ml *)
let str_global_with_key table k key r =
  if is_inline_custom r then find_custom r else Common.pp_global_with_key table k key r

let str_global table k r = str_global_with_key table k (repr_of_r r) r

let pp_global table k r = str (str_global table k r)

let pp_global_name table k r = str (Common.pp_global table k r)

let pp_instance_var t name = str "final " ++ t ++ str " " ++ name ++ str ";" ++ fnl()
let pp_java_constructor classname ty_name_list = 
  hv 2 (classname ++ paren (prlist_with_sep (fun () -> str ", ") (fun (t, name) -> t ++ str " " ++ name) ty_name_list) ++ str " {" ++ fnl() ++
      prlist_strict (fun (_, name) -> str "this." ++ name ++ str " = " ++ name ++ str ";" ++ fnl()) ty_name_list)
    ++ str "}" ++ fnl()


(* A [Singleton] inductive is a type synonym of its only field (the
   OCaml backend prints it as [type t = <field>]): the extraction core
   unwraps its constructor and its match at the term level, so a value of
   the type is the field's value, and a wrapper class would never match
   the use sites. Like a [Dtype], it is recorded and prints nothing; the
   field type was expanded by [expand_ind_aliases]. With [Set Extraction
   KeepSingleton] such an inductive is classified [Record] and gets a real
   class through [pp_ind]. *)
let pp_singleton packet =
  record_type_alias packet.ip_typename_ref (List.hd packet.ip_types.(0));
  mt ()

(* one [Inductive a := ... .]: an interface enclosing one class per
   constructor. Nesting keeps the constructor classes from clashing with the
   other classes of the extraction, see [Common.java_class_scope]. *)
let pp_one_ind table name cnames ctyps =
  let pp_constructor i typs =
    hv 2 (str "public static class " ++ cnames.(i) ++ str " implements " ++ name ++ str " {" ++ fnl() ++
    (* "value" is dummy, must be changed *)
      prlist_strict identity (List.mapi (fun j t -> pp_instance_var (pp_type table t) (cnames.(i) ++ str (string_of_int j))) typs)
        ++ fnl() ++
        hv 2 (pp_java_constructor cnames.(i) (List.mapi (fun j t -> (pp_type table t, cnames.(i) ++ str (string_of_int j))) typs)) ++ fnl() ++
    str "}") ++ fnl2()
  in
  name ++ str " {" ++ fnl()
  ++ v 0 (prvecti pp_constructor ctyps)
  ++ str "}" ++ fnl2()

(* [Inductive] may be mutual recursive. A block that only re-exports
   another one under a module alias never reaches this printer: see
   [Modutil.canonicalize_inductives]. *)
let pp_ind table ind =
  let initkwd = str "public interface " in
  let names =
    Array.mapi (fun i p -> if p.ip_logical then mt () else
                  pp_global_name table Type p.ip_typename_ref)
      ind.ind_packets
  in
  let cnames =
    Array.mapi
      (fun i p -> if p.ip_logical then [||] else
         Array.mapi (fun j _ -> pp_global table Cons p.ip_consnames_ref.(j))
           p.ip_types)
      ind.ind_packets
  in
  let rec pp i =
    if i >= Array.length ind.ind_packets then mt ()
    else
      let ip = ind.ind_packets.(i).ip_typename_ref in
      let p = ind.ind_packets.(i) in
      if is_custom ip then pp (i+1)
      else if p.ip_logical then pp_comment (str "logical inductive") ++ fnl() ++ pp (i+1)
      else (* essential *)
        initkwd ++
        pp_one_ind table names.(i) cnames.(i) p.ip_types ++
        pp (i+1)
  in
  pp 0

let pp_mind table i =
  match i.ind_kind with
    | Singleton -> pp_singleton i.ind_packets.(0)
    (* Declared like an ordinary inductive and matched in the same way;
       constructing a value is rejected (see [MLcons] in [pp_expr]). *)
    | Coinductive -> pp_ind table i
    (* A record's construction and match sites print exactly like an ordinary
       inductive's ([new Ctor(...)], [instanceof Ctor], positional [CtorN]
       fields), so its declaration must use the same scheme; the projection
       names carried by [Record] are not used. *)
    | Record _ | Standard -> pp_ind table i


let pp_decl table = function
  | Dind i ->
      let i = expand_ind_aliases i in
      record_ind i; pp_mind table i
  | Dtype (r, _, t) ->
      (* A custom type ([Extract Constant t => "..."]) has no [ml_type]
         body: the string itself is the expansion. Emit no declaration and
         leave references unregistered — type positions print the custom
         string via [pp_type_global]. *)
      if is_custom r then mt ()
      else
        let body = match t with
          (* An unrealized axiom type ([Axiom t : Type]) has no body; its
             values are treated as [Object], consistently with term-level
             axioms. A raw [Taxiom] must not be recorded: [pp_type] asserts
             on it. *)
          | Taxiom -> Tunknown
          | t -> expand_aliases t
        in
        record_type_alias r body;
        mt ()
  | Dfix (rv, defs, ty) ->
    (* Declare fields first, then assign in an instance initializer block.
       This avoids the "self-reference in initializer" error that occurs when a
       recursive lambda field initializer refers to the field being initialized. *)
    let n = Array.length rv in
    let ty = Array.map expand_aliases ty in
    (* Recorded before printing so that recursive references inside the
       bodies already find their own types. *)
    let () = Array.iteri (fun i r -> record_const_type r ty.(i)) rv in
    let decl i =
      if is_inline_custom rv.(i) then mt ()
      else str "static " ++ pp_type table ty.(i) ++ spc() ++ pp_global table Term rv.(i) ++ str ";" ++ fnl()
    in
    (* A member with a self tail call is wrapped in [$loopN] (see "Self tail
       calls"), unless its type has fewer arrows than it has lambdas: the
       [MLlam] case then casts the lambda to [Object] instead. *)
    let pp_def i =
      let self = SelfGlob rv.(i) in
      (* Rewritten here, and not for a custom member, whose body is not
         printed and must not make the rewriting give up. *)
      let def = elim_mutual_fix table defs.(i) in
      let pp ?tail () = pp_expr ?tail table (empty_env table ()) [] (Some ty.(i)) [] def in
      match tail_arity self def with
      | Some k when Int.equal (arrows_upto ty.(i) k) k ->
          record_tail_arity k;
          str "$loop" ++ int k ++ paren (pp ~tail:(Armed self) ())
      | _ -> pp ()
    in
    let init i =
      if is_inline_custom rv.(i) then mt ()
      else pp_global table Term rv.(i) ++ str " = " ++
        (if is_custom rv.(i) then str (find_custom rv.(i))
         else pp_def i) ++ str ";" ++ fnl()
    in
    Array.fold_left (++) (mt ()) (Array.init n decl) ++
    str "static {" ++ fnl() ++
    Array.fold_left (++) (mt ()) (Array.init n init) ++
    str "}" ++ fnl2()
  | Dterm (r, a, t) ->
      let t = expand_aliases t in
      record_const_type r t;
      if is_inline_custom r then mt ()
      else
        hov 2 (str "static " ++ pp_type table t ++ spc() ++ pp_global table Term r ++ str " = " ++
                        (if is_custom r then str (find_custom r)
                         else pp_expr table (empty_env table ()) [] (Some t) []
                                (elim_mutual_fix table a)) ++ str ";")
        ++ fnl2 ()


(* TODO : almost all definitions below are from Scheme.ml *)
let rec pp_structure_elem table = function
  | (l,SEdecl d) -> pp_decl table d
  | (l,SEmodule m) -> pp_module_expr table m.ml_mod_expr
  | (l,SEmodtype m) -> mt ()
      (* for the moment we simply discard module type *)

and pp_module_expr table = function
  | MEstruct (mp,sel) -> prlist_strict (fun e -> pp_structure_elem table e) sel
  | MEfunctor _ -> mt ()
      (* for the moment we simply discard unapplied functors *)
  | MEident _ | MEapply _ -> assert false
      (* should be expanded in extract_env *)

let pp_struct table id =
  let pp_sel (mp,sel) = State.with_visibility table mp [] begin fun table ->
    prlist_strict (fun e -> pp_structure_elem table e) sel
  end in
  let top_class = java_class_name id in
  fun structure ->
    reset_fix_arities ();
    reset_tail_arities ();
    reset_type_info ();
    State.set_java_top_class table top_class;
    let body = prlist_strict pp_sel structure in
    let arities =
      if Int.Set.mem 0 !fix_arities then Int.Set.add 1 !fix_arities
      else !fix_arities
    in
    str "class " ++ str top_class ++ str " {" ++ fnl() ++ fnl() ++
    str "static <A, B> B let(A val, Function<A, B> cont) { return cont.apply(val); }" ++
    fnl() ++ fnl() ++
    str "static <A> A error(String msg) { throw new RuntimeException(msg); }" ++
    fnl() ++ fnl() ++
    (* The dummy value replacing erased logical content ([MLdummy]). It is
       passed around and may even be applied at runtime, so it must be a
       benign value, never a throwing expression: self-application returns
       the value itself (same trick as the OCaml backend's [__]). *)
    str "static final Function<Object, Object> __dummy = new Function<Object, Object>() {" ++
    fnl() ++
    str "  public Object apply(Object x) { return this; }" ++
    fnl() ++
    str "};" ++
    fnl() ++ fnl() ++
    str "@SuppressWarnings(\"unchecked\")" ++
    fnl() ++
    str "static <A> A __() { return (A) __dummy; }" ++
    fnl() ++ fnl() ++
    Int.Set.fold (fun k pp -> pp ++ pp_fix_helper k) arities (mt ()) ++
    Int.Set.fold (fun k pp -> pp ++ pp_tail_helper k) !tail_arities (mt ()) ++
    body ++
    str "}" ++ fnl()
  
let file_naming state mp = file_of_modfile (State.get_table state) mp

let java_descr = {
  keywords = keywords;
  file_suffix = ".java";
  file_naming = file_naming;
  preamble = preamble;
  pp_struct = pp_struct;
  sig_suffix = None;
  sig_preamble = (fun _ _ _ _ _ -> mt ());
  pp_sig = (fun _ _ -> mt ());
  pp_decl = pp_decl;
}
