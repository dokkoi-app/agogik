# Named expressions / 表現の名前と定義

Agogik names four things a teacher puts into words in a lesson. Each is measured from the time each beat (or each stretch between
two onsets) takes, relative to what is expected there. Code: `AgogikCore/Sources/AgogikCore/Timing.swift`.

| Name | 日本語 | Definition |
|---|---|---|
| Held back | ため | two or more consecutive segments each take ≥ 10 % more time than expected, on average ≥ 12 % |
| Lengthened | 伸ばし | a single segment takes ≥ 25 % more time than expected while its neighbours do not |
| Moving ahead | 勢い | three or more consecutive segments each take ≥ 8 % less time, on average ≥ 10 %; marked *with a crescendo* when the level rises by 3 dB or more across them |
| Pause | 間 | between two onsets the sound falls 18 dB below the attack (or to the noise floor) and stays quiet for ≥ 0.25 s and ≥ 1.2 × the median time between the surrounding onsets |

## What "expected" means

**On the score** (a piece with a score, no model chosen): segments are beats. The expected time of a beat is the recording's own median
time per quarter note over the surrounding ±8 beats. A held-back passage is therefore slower than the music just around it, not slower
than a metronome.

**Against a model** (the teacher's demonstration, an earlier take, a historical recording): segments are the stretches between the model's
onsets, at least 0.3 s apart (beats, when both recordings were measured on the same score). The expected time is the model's time for the
same stretch, multiplied by the take's overall pace relative to the model over the surrounding ±12 segments. A take that is slower overall is
not "held back" everywhere: only where it spends its time differently from the model.

Pauses against a model are compared with the model's pause at the same place: the app reports a pause the model does not have, a pause the
model has and the take skips, and pauses that differ by 0.15 s or more.

## Intention or accident

With several takes compared with the same model (or measured on the same score), each expression of a take is counted in the other takes
when they show the same kind of expression at an overlapping place. "3 of 3 takes" means it happens every time, which points to an
intention; a difference that appears once is more likely an accident.

## Limits

- The thresholds are fixed and were chosen to match what a listener notices in a lesson; they are not fitted to data.
- Without a score the segments follow the model's onsets, so a single long note in the model is one segment.
- On a struck instrument with the pedal down, the sound may not fall far enough between phrases to count as a pause, even when the player
  breathes there: the time it takes still shows as held back or lengthened.
