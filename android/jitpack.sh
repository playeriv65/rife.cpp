#!/bin/sh
# Installs the released packages in Maven's local repository, under the names that JitPack gives to a repository with several: group GROUP.ARTIFACT, which is
# com.github.playeriv65.rife.cpp, and VERSION, the tag or commit that was asked for. The files are those of the release of the version in include/rife.h.
# It must be mvn that installs them, and not quietly: JitPack finds nothing in files that are only copied there, nor after mvn -q
set -eu
release=v$(for part in MAJOR MINOR PATCH; do sed -n "s/^#define RIFE_VERSION_$part //p" include/rife.h; done | paste -sd.)
from=https://github.com/playeriv65/rife.cpp/releases/download/$release
work=$(mktemp -d)
for name in rife-android rife-media3; do
  curl -sSfL "$from/$name.aar" -o "$work/$name.aar"
  curl -sSfL "$from/$name-sources.jar" -o "$work/$name-sources.jar"
  # The version that follows the name of a package of ours becomes VERSION; without the line about Gradle's metadata, which is not installed
  curl -sSfL "$from/$name.pom" | sed -e /published-with-gradle-metadata/d -e "s|<groupId>com.playeriv65<|<groupId>$GROUP.$ARTIFACT<|" \
    -e "/<artifactId>rife-/{n;s|<version>.*<|<version>$VERSION<|;}" > "$work/$name.pom"
  mvn -B install:install-file -Dfile="$work/$name.aar" -Dsources="$work/$name-sources.jar" -DpomFile="$work/$name.pom" -Dpackaging=aar
done
rm -r "$work"
