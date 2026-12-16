function sync-apple-secrets --description "Sync Apple signing and notarization secrets from 1Password to GitHub Actions"
    # Isolate credential handling, signal traps and cleanup from the interactive shell.
    command fish --no-config -c "$(functions __sync_apple_secrets_worker)
__sync_apple_secrets_worker \$argv" -- $argv
end

function __sync_apple_secrets_worker
    # Read all inputs before updating any repository. Never trace secret values.
    set -e fish_trace
    argparse -n sync-apple-secrets h/help n/dry-run s/signing-only 'notary-item=' -- $argv
    or exit 2
    if set -q _flag_help; or not set -q argv[1]
        echo 'Usage: sync-apple-secrets [--dry-run] [--signing-only | --notary-item NAME] OWNER/REPO ...

Copy the Developer ID identity from Personal / Apple Developer ID Application
to GitHub Actions. By default all targets also receive SwiftCast Notarization.
Use --notary-item for a different Personal item with Key ID, Issuer ID and
AuthKey_<Key ID>.p8. Use --signing-only to preserve existing notarization keys.
--dry-run reads credentials and tests GitHub encryption without saving changes.
Only use trusted repositories owned by the signed-in GitHub user.'
        set -q _flag_help; and exit 0
        exit 2
    end

    function fail
        echo "sync-apple-secrets: $argv" >&2
        exit 1
    end

    set item ht54m5enw4gf4jkjowdm4j44ey # SwiftCast Notarization
    if set -q _flag_notary_item
        set -q _flag_signing_only; and fail 'Choose either --notary-item or --signing-only.'
        string match -qr '^[^/]+$' -- "$_flag_notary_item"; or fail 'Invalid item name.'
        set item "$_flag_notary_item"
    end
    set -lx GH_HOST github.com
    set owner (gh api user --jq .login); or fail 'Check gh auth status.'
    set targets
    for repo in $argv
        string match -qr '^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$' -- "$repo"; or fail "Expected OWNER/REPO, got $repo"
        set parts (string split / -- "$repo")
        test "$parts[1]" = "$owner"; or fail "$repo is outside your account ($owner)."
        set actual (gh repo view "$repo" --json nameWithOwner,viewerPermission --jq 'select(.viewerPermission == "ADMIN") | .nameWithOwner')
        or fail "Cannot access $repo."
        test "$actual" = "$repo"; or fail "Check repository spelling, ownership and admin access for $repo."
        contains -- "$repo" $targets; or set -a targets "$repo"
    end

    umask 077
    set -g work (mktemp -d /private/tmp/sync-apple-secrets.XXXXXXXX); or fail 'Cannot create temporary directory.'
    function cleanup --on-event fish_exit
        command rm -rf -- "$work"
    end
    function interrupted --on-signal INT --on-signal TERM --on-signal HUP
        exit 130
    end
    function read_field
        op read --no-newline --out-file "$work/$argv[2]" "op://Personal/$argv[1]" >/dev/null
        and test -s "$work/$argv[2]"
        or fail "Cannot read $argv[1] from 1Password."
    end

    set signing qnd7bq7skbuncb7slc3xttz6ya # Apple Developer ID Application
    read_field "$signing/DeveloperID.p12" identity.p12
    read_field "$signing/password" MACOS_CERT_PASSWORD
    openssl pkcs12 -in "$work/identity.p12" -passin "file:$work/MACOS_CERT_PASSWORD" -noout
    or fail 'Cannot unlock the signing identity.'
    base64 -i "$work/identity.p12" >"$work/MACOS_CERT_P12"; or fail 'Cannot encode identity.'
    set names MACOS_CERT_P12 MACOS_CERT_PASSWORD
    if not set -q _flag_signing_only
        read_field "$item/Key ID" NOTARY_KEY_ID
        read_field "$item/Issuer ID" NOTARY_ISSUER_ID
        set id (cat "$work/NOTARY_KEY_ID")
        string match -qr '^[A-Z0-9]{10}$' -- "$id"; or fail 'Invalid Key ID.'
        string match -qr '^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$' -- (cat "$work/NOTARY_ISSUER_ID")
        or fail 'Invalid Issuer ID.'
        read_field "$item/AuthKey_$id.p8" NOTARY_KEY
        openssl pkey -in "$work/NOTARY_KEY" -check -noout >/dev/null; or fail 'Invalid API key.'
        set -a names NOTARY_KEY NOTARY_KEY_ID NOTARY_ISSUER_ID
    end

    set flags
    set action Updated
    if set -q _flag_dry_run
        set flags --no-store
        set action 'Dry run, verified'
    end
    for repo in $targets
        for name in $names
            gh secret set "$name" --app actions --repo "$repo" $flags <"$work/$name" >/dev/null
            or fail "Failed at $repo/$name. Earlier writes may have succeeded. Retry after fixing the error."
            echo "$action $repo/$name"
        end
    end
end
