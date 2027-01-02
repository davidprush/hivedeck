# Known issues in HiveDeck 2.5.1 (build 228)

HiveDeck 2.5.1 (build 228) is accepted as is. All of the following findings are deferred for evaluation in a future version.

1. **Fit-table alignment:** The pinned model column is misaligned with the corresponding fit results at both 780 pt and 1440 pt window widths. A model name can appear beside the fit result of a different model.
2. **Flaky re-pairing test:** The isolated re-pairing test, which removes Macs from a swarm and pairs them again, failed once in eight runs.
3. **Time to fail for an unreachable peer:** Pairing with one unreachable peer takes about 4.6 seconds to fail, or about 9.1 seconds when two unreachable addresses are given. The 2-second budget only prevents new retries from starting. It does not cancel the running connection probe or the pairing attempt's 3-second wait.
4. **Context picker:** The context picker shows the selected model's recommended context, but it does not show every model's recommended context.
5. **Future shared model store:** After merging the upcoming shared model store, the diagnostic real-turn check will reject models that exist only in the shared store or only in LM Studio as missing, because that check looks only in the Hugging Face cache.
6. **Closed or rebinding listener:** If the peer's listener is closed or restarting, the pairing attempt can time out without retrying.

## Other minor findings

- The final write in diagnostic real-turn mode refuses to overwrite existing files, but its failure is not reflected in the process exit code if an output path appears after the initial check.
