public class DriverCoinductive {
  static void check(String name, boolean ok) {
    if (!ok) {
      throw new AssertionError(name);
    }
  }

  static java_coinductive.nat nat(int i) {
    java_coinductive.nat n = new java_coinductive.nat.O();
    for (; i > 0; i--) {
      n = new java_coinductive.nat.S(n);
    }
    return n;
  }

  static int toInt(java_coinductive.nat n) {
    int i = 0;
    while (n instanceof java_coinductive.nat.S) {
      n = ((java_coinductive.nat.S) n).S0;
      i++;
    }
    return i;
  }

  static int built = 0;

  // An infinite value: the next world is built only when the field is called.
  static java_coinductive.world world(int tag) {
    built++;
    return new java_coinductive.world.World(
        n -> new java_coinductive.option.Some(world(tag + toInt(n))),
        nat(tag));
  }

  // A world that cannot step.
  static java_coinductive.world stuck() {
    return new java_coinductive.world.World(
        n -> new java_coinductive.option.None(), nat(0));
  }

  public static void main(String[] args) {
    // run 4 steps with inputs 4, 3, 2, 1: tag = 10
    java_coinductive.option r =
        java_coinductive.run.apply(nat(4)).apply(world(0));
    check("run", r instanceof java_coinductive.option.Some);
    java_coinductive.world w =
        (java_coinductive.world) ((java_coinductive.option.Some) r).Some0;
    check("tag", toInt(java_coinductive.tag.apply(w)) == 10);
    // the initial world and one per step
    check("worlds built on demand", built == 5);
    check("stuck", java_coinductive.run.apply(nat(1)).apply(stuck())
        instanceof java_coinductive.option.None);

    // hd_nat (Cons 2 _) = 3; the tail is never looked at
    check("stream", toInt(java_coinductive.hd_nat.apply(
        new java_coinductive.stream.Cons(nat(2), null))) == 3);

    // second (ECons 1 (OCons 2 ENil)) = 2, second ENil = 0
    java_coinductive.even_list nil = new java_coinductive.even_list.ENil();
    check("mutual", toInt(java_coinductive.second.apply(
        new java_coinductive.even_list.ECons(nat(1),
            new java_coinductive.odd_list.OCons(nat(2), nil)))) == 2);
    check("mutual (second constructor)",
        toInt(java_coinductive.second.apply(nil)) == 0);

    // unbox (Box 3) = 3
    check("single field", toInt(java_coinductive.unbox.apply(
        new java_coinductive.box.Box(nat(3)))) == 3);
  }
}
