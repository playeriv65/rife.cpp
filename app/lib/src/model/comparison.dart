/// What the right half of the demo shows while the left one has new frames, by the names of the program.
enum RightHalf {
  /// The film as it is.
  film,

  /// New frames by other methods.
  /// Optical flow
  dis,

  /// Motion compensation in blocks, as papers and patents about TV chips describe it
  memc,
}

/// The film that comes with the program. [version]: another one for another film, so that nothing is taken for a comparison of this one.
typedef Demo = ({String address, String version});
