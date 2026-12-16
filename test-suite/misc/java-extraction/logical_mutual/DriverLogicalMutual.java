public class DriverLogicalMutual {
  static void check(String name, boolean ok) {
    if (!ok) {
      throw new AssertionError(name);
    }
  }

  public static void main(String[] args) {
    java_logical_mutual.nat one =
        new java_logical_mutual.nat.S(new java_logical_mutual.nat.O());
    // ind_head (ICons 1 INil) = 1
    check("inductive", java_logical_mutual.ind_head.apply(
        new java_logical_mutual.ind_set.ICons(one,
            new java_logical_mutual.ind_set.INil())) == one);
    // coind_head (CCons 1 CNil) = 1
    check("coinductive", java_logical_mutual.coind_head.apply(
        new java_logical_mutual.coind_set.CCons(one,
            new java_logical_mutual.coind_set.CNil())) == one);
  }
}
