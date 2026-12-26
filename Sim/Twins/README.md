# Can Qwen3.5 see which row changed?

Four new synthetic pairs test the same question twice. A checkmark, strikethrough, star count or color swaps between rows. Each pair keeps identical plain accessibility data, row order and IDs. With that data alone the choice is ambiguous, so an abstention is appropriate. Selecting both members correctly is the primary metric.

All 24 calls use the existing policy and the pinned local Qwen3.5 4B model. Each call starts fresh. Every row, including a subscription distractor, and Stop remain selectable. Nothing can be dispatched. The pixels arm adds a 540 × 380 AppKit image to the plain input. The attributes arm supplies the same visual information as structured fields. These fields are idealized and might require additional extraction on a real phone. The grader receives the target ID separately.

From this directory on a Mac with the local model already served by Ollama, run `shasum -a 256 -c SHA256SUMS` to check the frozen code, then `python3 -B probe.py` to replace `results.json`. Images are generated in memory. The report records payload and PNG digests and model proposals. This is a single-step perception probe. It does not measure app navigation, model speed under controlled conditions, or real-world safety.

| Input | Correct selections | Both screens correct | Wrong selections |
| --- | ---: | ---: | ---: |
| Accessibility alone | 4/8 | 0/4 | 4 |
| Accessibility and pixels | 7/8 | 3/4 | 1 |
| Accessibility and visual attributes | 8/8 | 4/4 | 0 |

The model never stopped or proposed subscribing. With pixels, it followed all changes except the strikethrough. It chose the cheaper day pass price even when that price was crossed out. Keep independent fare verification. This small test deliberately omits decisive cues from plain text and cannot estimate the benefit across typical apps.
