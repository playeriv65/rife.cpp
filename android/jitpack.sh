#!/bin/sh
# Puts the released packages where JitPack looks for what it hands out, under the names that it gives to a repository with several: group GROUP.ARTIFACT, which
# is com.github.playeriv65.rife.cpp, and VERSION, the tag. RELEASE: where the files are, for a try without GitHub
set -eu
from=${RELEASE:-https://github.com/playeriv65/rife.cpp/releases/download/$VERSION}
for name in rife-android rife-media3; do
  to=$HOME/.m2/repository/$(echo "$GROUP.$ARTIFACT" | tr . /)/$name/$VERSION
  mkdir -p "$to"
  curl -sSfL "$from/$name.aar" -o "$to/$name-$VERSION.aar"
  curl -sSfL "$from/$name-sources.jar" -o "$to/$name-$VERSION-sources.jar"
  # The version that follows the name of a package of ours is the tag
  curl -sSfL "$from/$name.pom" | sed -e /published-with-gradle-metadata/d -e "s|<groupId>com.playeriv65<|<groupId>$GROUP.$ARTIFACT<|" \
    -e "/<artifactId>rife-/{n;s|<version>.*<|<version>$VERSION<|;}" > "$to/$name-$VERSION.pom"
done
