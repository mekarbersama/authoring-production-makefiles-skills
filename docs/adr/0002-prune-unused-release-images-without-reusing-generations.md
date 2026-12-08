# Prune unused release images without reusing generations

Superseded by [ADR 0003](0003-manage-local-images-with-podman.md).

Hosts accumulate multiple **build generations** across **source revisions**, and operators need both exact rollback (`make install COMMIT=<sha> GENERATION=<n>`) and a way to reclaim storage from **unused release images**. Pruning must protect images referenced by a stopped **registration**, any existing container, or tags outside the generation records.

Pruning preserves immutable generation records and marks pruned generations (via a hard-linked `.pruned` marker) instead of deleting the record or reusing its number. An ordinary `make build` or `make install` that finds the latest generation pruned builds the next numbered generation, while an exact `COMMIT=<sha> GENERATION=<n>` selection keeps its meaning and explicitly reports when that generation was pruned. A missing image without a prune marker still fails verification as unexpected store drift.

## Considered Options

- **Delete pruned generation records and reuse their numbers.** Simplifies state directory cleanup at the cost of making `COMMIT=<sha> GENERATION=<n>` ambiguous over time and hiding the difference between a pruned build and unexpected image loss.
- **Forbid pruning while keeping exact rollback.** Keeps every recorded generation available at the cost of unbounded local image storage growth on production hosts.
