# The Recording is the source of truth; live results are a preview

In Live Mode, the live analyzer can miss frames that still reach the Recording (thermal limits, backpressure), and the reverse can also happen. A Test Run's Measurements are therefore always produced by a full Analysis of the saved Recording after recording stops, using the same pipeline as Replay Mode and reprocessing. The numbers shown during capture are a Live Preview only. To keep the preview close to the final result, the live analyzer and the file writer consume the same sample buffers (one video data output feeding both the analyzer and an `AVAssetWriter`), not a separate movie-file output.

## Consequences

- Ending a live run includes a short analysis pass before the final numbers appear.
- The Live Preview can differ slightly from the final result, because it analyzes raw camera frames while the Analysis reads HEVC-decoded frames from the Recording. The guarantee is narrower: the same Recording, Detection Settings and algorithm version always produce the same result. `run.json` stores the algorithm version for this reason.
- The live analyzer reduces each frame to its region signals inside the capture callback and does not keep camera buffers, so a slow analysis cannot starve the recording.
