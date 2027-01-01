#!/bin/zsh
# Puts one logo into Logos/Firmen.xcassets, which git ignores: only for the app you build for yourself. See docs/provider-logos.md.
#
# Usage: tools/add-logo.sh Bank dkb logo.svg            one color, drawn in white or black on the color of the provider
#        tools/add-logo.sh Contract allianz logo.png --original   keeps its own colors: a square tile with its ground, 240 pixels
set -euo pipefail
repo=${0:A:h:h}
kind=${1:-} id=${2:-} file=${3:-} look=template
[[ "${4:-}" == "--original" ]] && look=original
[[ "$kind" == (Bank|Contract) && "$id" =~ ^[a-z0-9][a-z0-9-]*$ && -f "$file" && "${file:e:l}" == (svg|pdf|png) ]] || { sed -n 2,6p $0; exit 2; }
grep -q "init(\"$id\"" $repo/Sources/FinanzVaultKit/Provider.swift || { echo "Provider.swift has no \"$id\""; exit 1; }
name="${kind}_$id" type=${file:e:l}
set="$repo/Logos/Firmen.xcassets/$name.imageset"
rm -rf "$set"; mkdir -p "$set"
cp -X "$file" "$set/$name.$type"
print -r -- "{
  \"images\" : [ { \"filename\" : \"$name.$type\", \"idiom\" : \"universal\" } ],
  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 },
  \"properties\" : { \"preserves-vector-representation\" : $([[ $type == png ]] && echo false || echo true), \"template-rendering-intent\" : \"$look\" }
}" > "$set/Contents.json"
echo "added $name"
