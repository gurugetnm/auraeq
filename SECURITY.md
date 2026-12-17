# Security policy

## Supported versions

| Version | Supported |
|---|---|
| 0.1.x | Yes |

## Reporting a vulnerability

Please **don't** open a public issue for a security problem. Report it privately
through GitHub: open the repository's **Security** tab and choose **Report a
vulnerability**. Include what you found, how to reproduce it, and the macOS and
AuraEQ versions.

You'll get an acknowledgement within a week. Fixes are released as a new
version and credited in the changelog unless you'd rather stay anonymous.

## What AuraEQ can access

AuraEQ asks for one permission, **System Audio Recording**, so it can filter what
your apps play. It has no networking code, requests no microphone access, writes
no audio to disk, and stores its settings in
`~/Library/Application Support/AuraEQ/`.

## Release signing

Releases are signed with a self-signed certificate and are not notarised by
Apple. Check a download against `SHA256SUMS.txt` on its release page, and only
download AuraEQ from https://github.com/gurugetnm/auraeq/releases.
