# Read by the build scripts: who builds this app. Your own values belong in
# local.env beside build.sh, which never goes into git (see local.env.example).
ids_root="${0:A:h}"; while [[ ! -f "$ids_root/Package.swift" && "$ids_root" != / ]]; do ids_root="${ids_root:h}"; done
[[ -f "$ids_root/local.env" ]] && source "$ids_root/local.env"
export FV_ID="${FV_ID:-org.example.finanzvault}" FV_TEAM="${FV_TEAM:-}"
# Writes a file with the values in place of __ID__ and __TEAM__.
fill_ids() { sed -e "s/__ID__/$FV_ID/g" -e "s/__TEAM__/$FV_TEAM/g" "$1"; }
# For everything that needs a developer account.
need_team() { [[ -n "$FV_TEAM" && "$FV_ID" != org.example.* ]] || { echo "Trage zuerst deine Team-ID und Kennung in local.env ein (Vorlage: local.env.example)."; exit 1; } }
