import java.util.function.Function;

public class DriverCoinductive {
  static java_coinductive.nat intToNat(int n) {
    java_coinductive.nat r = new java_coinductive.nat.O();
    for (int i = 0; i < n; i++) {
      r = new java_coinductive.nat.S(r);
    }
    return r;
  }

  static int natToInt(java_coinductive.nat n) {
    int i = 0;
    while (n instanceof java_coinductive.nat.S) {
      i++;
      n = ((java_coinductive.nat.S) n).S0;
    }
    return i;
  }

  static void check(String name, int expected, java_coinductive.nat actual) {
    int shown = natToInt(actual);
    if (expected != shown) {
      throw new AssertionError(name + ": expected " + expected + " but got " + shown);
    }
  }

  // The stream 10, 11, ..., 10 + len - 1 followed by null: the extracted
  // code never looks past the elements it needs.
  static java_coinductive.stream prefix(int len) {
    java_coinductive.stream s = null;
    for (int i = len - 1; i >= 0; i--) {
      s = new java_coinductive.stream.Cons(intToNat(10 + i), s);
    }
    return s;
  }

  // Like CompCert's world: the rest hides behind a function field, so it
  // is built eagerly. Input 3 has no successor; input k leads to
  // world(m + k + 1).
  static java_coinductive.world world(int m) {
    Function<java_coinductive.nat, java_coinductive.option> next = k -> {
      int ki = natToInt(k);
      if (ki == 3) {
        return new java_coinductive.option.None();
      }
      return new java_coinductive.option.Some(world(m + ki + 1));
    };
    return new java_coinductive.world.World(next, intToNat(m));
  }

  static void checkWalk(String name, Integer expected, int inputs) {
    java_coinductive.option r = java_coinductive.walk.apply(intToNat(inputs)).apply(world(0));
    if (expected == null) {
      if (!(r instanceof java_coinductive.option.None)) {
        throw new AssertionError(name + ": expected None");
      }
    } else {
      if (!(r instanceof java_coinductive.option.Some s)) {
        throw new AssertionError(name + ": expected Some");
      }
      check(name, expected, (java_coinductive.nat) s.Some0);
    }
  }

  public static void main(String[] args) {
    java_coinductive.stream s = prefix(4);
    check("hd", 10, java_coinductive.hd.apply(s));
    check("nth 0", 10, java_coinductive.nth.apply(intToNat(0)).apply(s));
    check("nth 3", 13, java_coinductive.nth.apply(intToNat(3)).apply(s));

    java_coinductive.cstream cs = new java_coinductive.cstream.CCons(intToNat(1),
        new java_coinductive.cstream.CCons(intToNat(2), null));
    check("chd2_nat", 2, java_coinductive.chd2_nat.apply(cs));

    check("out", 7, java_coinductive.out.apply(world(7)));
    // walk 0: world(0); walk 2: inputs 1, 0 lead to world(2), world(3);
    // walk 3: inputs 2, 1, 0 lead to world(3), world(5), world(6);
    // walk 5: input 4 leads to world(5), where input 3 has no successor.
    checkWalk("walk 0", 0, 0);
    checkWalk("walk 2", 3, 2);
    checkWalk("walk 3", 6, 3);
    checkWalk("walk 5", null, 5);

    java_coinductive.wrap inner = new java_coinductive.wrap.Wrap(null);
    if (java_coinductive.rewrap.apply(new java_coinductive.wrap.Wrap(inner)) != inner) {
      throw new AssertionError("rewrap");
    }

    java_coinductive.ping p = new java_coinductive.ping.Ping(intToNat(0),
        new java_coinductive.pong.Pong(new java_coinductive.ping.Ping(intToNat(5), null)));
    check("ping_n", 5, java_coinductive.ping_n.apply(p));

    java_coinductive.pstream ps = new java_coinductive.pstream.Build_pstream(intToNat(1),
        new java_coinductive.pstream.Build_pstream(intToNat(2), null));
    check("phd2", 2, java_coinductive.phd2.apply(ps));

    System.out.println("coinductive: OK");
  }
}
