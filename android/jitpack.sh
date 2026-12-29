#!/bin/sh
# Puts the released package where JitPack looks for what it hands out, under the names that it gives: GROUP, ARTIFACT and VERSION, the tag.
# RELEASE: where the files are, for a try without GitHub
set -eu
from=${RELEASE:-https://github.com/playeriv65/rife.cpp/releases/download/$VERSION}
to=${HOME}/.m2/repository/$(echo "$GROUP" | tr . /)/$ARTIFACT/$VERSION
mkdir -p "$to"
curl -sSfL "$from/rife-android.aar" -o "$to/$ARTIFACT-$VERSION.aar"
curl -sSfL "$from/rife-android-sources.jar" -o "$to/$ARTIFACT-$VERSION-sources.jar"
curl -sSfL "$from/rife-android.pom" | sed -e /published-with-gradle-metadata/d -e "s|<groupId>com.playeriv65<|<groupId>$GROUP<|" -e "s|<artifactId>rife-android<|<artifactId>$ARTIFACT<|" \
  -e "/<artifactId>$ARTIFACT</{n;s|<version>.*<|<version>$VERSION<|;}" > "$to/$ARTIFACT-$VERSION.pom"
