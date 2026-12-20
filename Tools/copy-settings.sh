#!/usr/bin/env bash
# Copies your original ConsolePort settings to ConsolePortEdited,
# so the edited version starts with exactly the same setup.
# The original files are only read, never changed.
# Close World of Warcraft completely before running this.
#
# Usage: bash copy-settings.sh [path to the WTF folder]
# Without a path it searches your home folder for World of Warcraft WTF folders.

set -u

if [ $# -ge 1 ]; then
	wtf_dirs=("$1")
else
	mapfile -t wtf_dirs < <(find "$HOME" -type d -path "*World of Warcraft/_*_/WTF" 2>/dev/null)
fi

if [ ${#wtf_dirs[@]} -eq 0 ]; then
	echo "No World of Warcraft WTF folder found. Run again with the path, e.g.:"
	echo "  bash copy-settings.sh \"/path/to/World of Warcraft/_retail_/WTF\""
	exit 1
fi

copied=0
skipped=0
for wtf in "${wtf_dirs[@]}"; do
	echo "== $wtf"
	while IFS= read -r -d '' src; do
		dir=$(dirname "$src")
		base=$(basename "$src")
		dst="$dir/ConsolePortEdited${base#ConsolePort}"
		if [ -e "$dst" ]; then
			echo "   skip (already exists): ${dst#$wtf/}"
			skipped=$((skipped + 1))
		else
			cp -p "$src" "$dst" && echo "   copied: ${src#$wtf/} -> $(basename "$dst")"
			copied=$((copied + 1))
		fi
	done < <(find "$wtf/Account" -path "*/SavedVariables/*" -type f \
		\( -name "ConsolePort.lua" -o -name "ConsolePort_*.lua" \) -print0 2>/dev/null)
done

echo
echo "Done: $copied copied, $skipped skipped."
