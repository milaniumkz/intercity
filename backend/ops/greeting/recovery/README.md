Offline prototype only. Never enable without a tested credential store, rollback
and explicit proof of the running image, container ID and original boot ID.
No installation step runs in CI. No instance creation or activation is supported.

On a matched isolated server with TPM2, seal only worker and report policies
and provider data in named systemd encrypted credentials (worker, report,
provider) with hardware binding and expiry before Jan 1 UTC. Never copy the
activation policy. Require a protected manifest with boot, id and image from
the verified original worker. Back up unit, enablement state and manifest
before installation. Test decrypt, auth denial and post-boot bind mounts
against a disposable synthetic instance on the same OS first. If approved,
enable only for a later boot, never start during installation. Rollback must
disable only this unit, restore the saved configuration and preserve receipts,
current worker and live tmpfs. Do not deploy on the December 30 VPS without
a validated credential store. No catch-up or recreation of missing containers.
