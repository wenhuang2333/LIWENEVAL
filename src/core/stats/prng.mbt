///|
/// Deterministic SplitMix64 mixing function (bit-exact across all 4 MoonBit backends).
pub fn splitmix64(x : UInt64) -> UInt64 {
  let mut z = x + 0x9E3779B97F4A7C15UL
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

///|
/// Convert a 64-bit unsigned integer into an exact IEEE-754 uniform Double in `[0.0, 1.0)`.
pub fn u64_to_unit_double(h : UInt64) -> Double {
  (h >> 11).to_double() * (1.0 / 9007199254740992.0)
}

///|
/// Deterministic Xoshiro256++ PRNG seeded via SplitMix64 for reproducible bootstrap and permutations.
pub struct Xoshiro256PlusPlus {
  priv mut s0 : UInt64
  priv mut s1 : UInt64
  priv mut s2 : UInt64
  priv mut s3 : UInt64
}

///|
fn rotl64(x : UInt64, k : Int32) -> UInt64 {
  (x << k) | (x >> (64 - k))
}

///|
/// Construct a deterministic `Xoshiro256PlusPlus` stream from a 64-bit seed.
pub fn Xoshiro256PlusPlus::from_seed(seed : UInt64) -> Xoshiro256PlusPlus {
  let s0 = splitmix64(seed)
  let s1 = splitmix64(s0)
  let s2 = splitmix64(s1)
  let s3 = splitmix64(s2)
  { s0, s1, s2, s3, }
}

///|
/// Advance the generator and return the next 64-bit unsigned word.
pub fn Xoshiro256PlusPlus::next_u64(self : Xoshiro256PlusPlus) -> UInt64 {
  let result = rotl64(self.s0 + self.s3, 23) + self.s0
  let t = self.s1 << 17
  self.s2 = self.s2 ^ self.s0
  self.s3 = self.s3 ^ self.s1
  self.s1 = self.s1 ^ self.s2
  self.s0 = self.s0 ^ self.s3
  self.s2 = self.s2 ^ t
  self.s3 = rotl64(self.s3, 45)
  result
}

///|
/// Return a uniform integer in `[0, bound)` without modulo bias.
pub fn Xoshiro256PlusPlus::next_index(
  self : Xoshiro256PlusPlus,
  bound : Int32,
) -> Int32 {
  if bound <= 1 {
    return 0
  }
  let b = bound.to_uint64()
  let threshold = (0UL - b) % b
  while true {
    let r = self.next_u64()
    if r >= threshold {
      return (r % b).to_int()
    }
  }
  0
}

///|
/// Return a uniform Double in `[0.0, 1.0)`.
pub fn Xoshiro256PlusPlus::next_double(self : Xoshiro256PlusPlus) -> Double {
  u64_to_unit_double(self.next_u64())
}
