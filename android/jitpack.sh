#!/bin/sh
# Installs the released packages in Maven's local repository as the one package com.github.playeriv65:rife.cpp: rife-android, and rife-media3 as its classifier
# `media3`. One, because JitPack cannot serve several of a repository with a dot in its name: it reads the group com.github.playeriv65.rife.cpp as a
# repository `rife`. The files are those of the release of the version in include/rife.h; GROUP, ARTIFACT and VERSION (the tag or commit) are JitPack's.
# It must be mvn that installs them, and not quietly: JitPack finds nothing in files that are only copied there, nor after mvn -q
set -eu
release=v$(for part in MAJOR MINOR PATCH; do sed -n "s/^#define RIFE_VERSION_$part //p" include/rife.h; done | paste -sd.)
from=https://github.com/playeriv65/rife.cpp/releases/download/$release
work=$(mktemp -d)
for file in rife-android.aar rife-android-sources.jar rife-android.pom rife-media3.aar rife-media3-sources.jar; do
  curl -sSfL "$from/$file" -o "$work/$file"
done
# rife-android's own description under the new name, without the line about Gradle's metadata, which is not installed
sed -e /published-with-gradle-metadata/d -e "s|<groupId>com.playeriv65<|<groupId>$GROUP<|" -e "s|<artifactId>rife-android<|<artifactId>$ARTIFACT<|" \
  -e "s|^  <version>.*<|  <version>$VERSION<|" "$work/rife-android.pom" > "$work/pom.xml"
mvn -B install:install-file -Dfile="$work/rife-android.aar" -Dsources="$work/rife-android-sources.jar" -DpomFile="$work/pom.xml" -Dpackaging=aar
for part in "media3 aar rife-media3.aar" "media3-sources jar rife-media3-sources.jar"; do
  set -- $part
  mvn -B install:install-file -Dfile="$work/$3" -DgroupId="$GROUP" -DartifactId="$ARTIFACT" -Dversion="$VERSION" -Dclassifier="$1" -Dpackaging="$2" \
    -DgeneratePom=false
done
