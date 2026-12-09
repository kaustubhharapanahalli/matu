# Advisor sync

The user reported baseline results and early results for the spectral gating block. The advisor asked for a full DCRNN rerun and five seeds per experiment, and the two agreed to target the workshop deadline.

## People

- Me: PhD student
- Advisor

## Action items

- [ ] [01:05] Rerun DCRNN with the full 100 epochs. (owner: Me)
- [ ] [02:32] Run five seeds for the baseline and the new block. (owner: Me)
- [ ] [03:47] Send the method section draft by Monday. (owner: Me)
- [ ] [03:59] Ask Priya to review the related work. (owner: Advisor)

## Your notes, filled out

- [02:06] how many seeds?
  Only one seed had been run. The advisor asked for at least five seeds with mean and standard deviation.
- ◆ [03:36] Mark
  The advisor asked for a draft of the method section by Monday, and the user agreed.

## Topics

### [00:31] DCRNN gap on the baseline runs

Graph WaveNet is close to its published MAE but DCRNN is about 5% worse, probably because it trained for 80 epochs, not 100.

- [00:31] **Result:** Graph WaveNet is within 2% of the published MAE on METR-LA and PEMS-BAY.
- [00:51] **Likely cause:** The advisor thinks the DCRNN gap comes from training 80 instead of 100 epochs.

### [01:50] Spectral gating block and seed count

The new block gives about 1% lower MAE at 15 minutes on one seed, which may be noise, so every table will use five seeds.

- The block is implemented and unit-tested but not yet tuned.
- [02:39] **Decision:** Every table uses five seeds, with mean and standard deviation.

### [03:32] Logistics

The paper targets the workshop; the method section is due Monday.

- [03:47] **Deadline:** The method section draft is due Monday.

## Progress since last time

- [00:31] Baseline runs finished on METR-LA and PEMS-BAY; Graph WaveNet is within 2% of the published MAE, DCRNN about 5% worse.
- [01:50] Spectral gating block implemented and unit-tested, not yet tuned; about 1% lower MAE at the 15-minute horizon on one seed.

## Feedback and advice

- [00:51] The DCRNN gap may come from training 80 instead of 100 epochs.
- [02:04] A 1% gain on a single seed could be noise.

## Decisions

- [02:39] Every table in the paper uses five seeds, reporting mean and standard deviation.
- [03:32] Target the workshop rather than the main conference.

## Open questions

- [04:07] Whether to include the PEMS-BAY ablation; decide after the five-seed results.

---

_Summarised by fixture-model._
