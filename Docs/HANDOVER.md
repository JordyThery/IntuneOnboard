# Handover: 28 December 2026

The state of Intune Onboard on that date. 1.4.1 (build 64) is the latest
release. Planned work is in `ROADMAP.md`.

## To do well before 1 February 2027: publish the G2 package

The published `IntuneOnboard-1.4.1.pkg` is signed with the old Installer
certificate. It stops installing on 1 February 2027. Publish the replacement
well before that date, so administrators have time to switch.

**Ready, not published** (28 December 2026):

- Package: `~/Developer/_releases/onboard-g2-resigned/IntuneOnboard-1.4.1.pkg`
- SHA-256: `62248fa09112a947e725c4ba0d53d7ab9a8ebc38180e8a311d10db8ae316180e`
- Built from the tag `v1.4.1`, with the same version and build number. Signed
  with the new G2 Installer certificate (valid until 27 January 2028),
  notarized and stapled.
- It has 69 extra hidden `._` entries, which only hold macOS's
  `com.apple.provenance` marker. Jordy decided to keep the package like this.

**Still to do, in this order:**

1. Jordy test-installs the package on a separate Mac. Not done yet.
2. After that, and when Jordy says to publish: add a copy named
   `IntuneOnboard-1.4.1-G2.pkg` to the existing GitHub release `v1.4.1`, next to
   the old file. Renaming doesn't change the checksum. Don't take the package
   from `dist/`: that one is the old package.
3. Update the release notes of `v1.4.1` with the new file name and checksum,
   and say that only the signature is new. The old checksum there is
   `26b2b8f1923747cb3e4d4384db838d13e5eddb0c189aed3f4964a3a0a30d78dd`.
4. Download the published file and check that its SHA-256 matches.
5. Administrators replace the package in their deployment with the new file.
