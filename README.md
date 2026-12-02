# Amber's installer

This folder is published as the public repository `summationai/amber-install`. It holds the installer and nothing else. The installer pins the public half of Amber's release key, and it trusts no other key.

## The install line

Copy this line from this repository's page on GitHub, and from nowhere else:

```
curl -fsSL https://raw.githubusercontent.com/summationai/amber-install/COMMIT/install.sh | sh
```

`COMMIT` is the full commit of this repository that holds the published installer. The line names one commit, so the installer's bytes cannot change without a new line. The site and the guide link to this page. They do not show the line themselves.

## What it checks

1. This machine's `ssh-keygen` checks a signature: OpenSSH 8.1 or later. On Linux it comes with `openssh-client`.
2. `releases/latest.json` in the release bucket carries Amber's signature, and its expiry is later than this machine's clock.
3. The release's manifest has the SHA-256 that `latest.json` names, and carries Amber's signature.
4. The release is not older than the one installed here, by the sequence in the signed `latest.json`. The sequence grows only when the release moves to a later commit of main.
5. The bundle for this machine has the SHA-256 that the manifest names.

If any check fails, the installer stops and changes nothing.

## Before it is published

The values `@RELEASES_URL@`, `@RELEASE_KEY@`, `@DOOR_URL@`, `@DOOR_NAME@` and `@DOOR_PIN@` at the top of `install.sh` are placeholders. While any of them is still a placeholder, the installer stops and changes nothing. rc makes the release key and the bucket (`specs/self-serve.md`, calls 5 and 6). Then one commit of this repository fills them.
