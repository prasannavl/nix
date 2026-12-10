#!/bin/sh
# Runs in the pinned provider image before its HTTP listener is started.
set -eu

owner=$1
email=$2
shift 2
export GOATCOUNTER_DB="${GOATCOUNTER_DB:-sqlite+goatcounter-data/goatcounter.sqlite3}"
IFS= read -r password || test -n "$password"

# Nix validates hostnames and the email before they reach these queries.
scalar() {
	rows=$(goatcounter db query -format csv "$1") || return 1
	printf '%s\n' "$rows" | tail -n 1
}

site_status() {
	scalar "select coalesce((select case when state='a' and $2 then 'ready' else 'conflict' end
        from sites where lower(cname)=lower('$1')), 'missing') as status"
}

goatcounter db migrate all -createdb
status=$(site_status "$owner" "parent is null")
case "$status" in
missing) GOATCOUNTER_PASSWORD=$password goatcounter db create site -vhost "$owner" -user.email "$email" ;;
ready) ;;
*)
	echo 'GoatCounter owner hostname belongs to a deleted or linked site.' >&2
	exit 1
	;;
esac

owner_id=$(scalar "select site_id from sites where lower(cname)=lower('$owner')")
users=$(scalar "select count(*) from users where site_id=$owner_id and lower(email)=lower('$email')")
if [ "$users" = 0 ]; then
	GOATCOUNTER_PASSWORD=$password goatcounter db create user -site "$owner" -email "$email" -access superuser
fi
unset password

for host; do
	status=$(site_status "$host" "parent=$owner_id")
	case "$status" in
	missing) goatcounter db create site -vhost "$host" -link "$owner" ;;
	ready) ;;
	*)
		echo "GoatCounter report $host belongs to another account or is deleted." >&2
		exit 1
		;;
	esac
done
