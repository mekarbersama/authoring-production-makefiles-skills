# Manage local images with Podman

Operators use Podman commands to remove local images. Retire `make image-prune` and its
confirmation, protection checks and recovery journal. This simplifies the Make contract
and supports removals made directly with Podman. A stopped **registration** whose
containers were removed can lose its images to `podman image prune -a`.

When an ordinary `make build` or `make install` finds a recorded image in the latest
**build generation** missing, build the next generation. Preserve the earlier record
and reserve its number permanently so the image tag retains its meaning. Fail on an
image ID mismatch or a Podman store or inspection error, including when a different
image in the same generation is missing.

Exact `COMMIT` + `GENERATION` selection requires all recorded images and IDs to match.
Recognize existing `.pruned` hard links as marking unavailable generations. Existing
hosts retain their records and markers.
