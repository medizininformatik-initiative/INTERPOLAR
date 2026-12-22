# Cohort calculation rules

These rules describe the current calculation for the sections listed below.
The working workbook records the rules beside the corresponding rows.
Apply each rule to the selected station, study, FAS and subgroup.

## Medication analyses

A completed medication analysis (MedA) must have REDCap status `Complete`
and a recorded date and time within the hospital case. The first MedA in
this section means the earliest completed MedA of that case.

At the earliest time, the lowest numeric REDCap repeat instance takes precedence.
Missing instances at that time are also possible first analyses. When several
candidates remain, evaluate each result separately. For example, one versus
three algorithmic MRPs gives a definite positive case count and an unknown MRP
total. An unknown case-level count makes the corresponding total unavailable.
FAS 3, 4, 4.1 and 4.2 each include only definite members, using the candidates
during the first INTERPOLAR stay. Local diagnostics list the tied candidates
in `ambiguous_first_medas.csv`.

| Measure | Reference population and N | Numerator or case-level value | Missing information |
|---|---|---|---|
| Cases with a first completed MedA | All cases in the selected group. | Count cases whose first completed MedA matches the location in the row. | Zero. No matching MedA counts as no. |
| Number of completed MedAs | All cases in the selected group. | Count distinct completed MedAs per case in the location in the row. | Zero. No matching MedA counts as zero. |
| Days until the first completed MedA | Cases with a calculable interval. | Days from hospital admission or first known IP entry to the first completed MedA. The interval from IP entry can be negative. | Cases without a dated completed MedA in the hospital case or without the admission time named in the row. |
| Days until the first completed MedA on the first INTERPOLAR ward | Cases with a calculable interval whose first completed MedA of the hospital case falls within the first known IP stay. | Days from the admission point named in the row to the first completed MedA of the hospital case. | Cases without a dated completed MedA, with their first completed MedA outside the first known IP stay, or without the admission time named in the row. |
| First completed MedA before or at first operation start | Cases with a first completed MedA and an evaluable first operation start in the same hospital case. | Cases whose first completed MedA was before or at the first operation start. N minus n counts cases whose first completed MedA was after it. | Cases without an eligible operation or with no comparable first-event times. |

A later known IP stay includes a return to the same ward. A MedA outside
known IP stays after the first IP stay has no matching known IP interval.

For operation timing, use the same first completed MedA as in the location
rows. Select OPS chapter 5 procedures linked to the hospital case. Supplemental
codes 5-93 to 5-99 do not provide a separate operation start. If an eligible
operation has no recorded start time, the first operation time is unknown.

## Encounter and Procedure status

Exclude Encounters with status `planned`, `cancelled` or `entered-in-error`
from ward stays, hospital cases and previous admissions. Exclude ward assignments
linked to an excluded Encounter or hospital case.

Exclude Procedures with status `preparation`, `not-done` or
`entered-in-error` from OPS counts and operation timing. Both resource types
remain eligible when their status is missing or unknown.

## Overlapping hospital stays

Before FAS 1, check each source separately. Compare each hospital case with
an overnight INTERPOLAR stay against the patient's other facility encounters
(`einrichtungskontakt`, class `IMP` or `SS`), including completed stays outside
INTERPOLAR. Apply the Encounter status exclusions above. Count distinct hospital
case IDs once per patient. Transfers within one case do not trigger exclusion.

Both stays must have a known start and end, with start strictly before end.
They overlap if the later start is earlier than the earlier end. One such pair
excludes all cases of that patient in this source, including unrelated stays.
Missing or inconsistent times alone do not trigger exclusion. If discharge
and admission coincide, the laboratory result at that instant belongs to the
new stay only. Other laboratory window boundaries remain inclusive.

Each source's `cohort_quality.csv` counts patients and cases before this check,
excluded patients, directly overlapping cases, other cases lost with the same
patient, and cases with an unassessable interval. The latter can also be lost
through another case. The two FAS 1 counts show how many excluded cases would
otherwise qualify and how many of those were lost only through another case.
Each case counts once even if it qualifies for both TRS and RES.

The local `overlapping_hospital_cases.csv` shows the case identifiers, UTC
timestamps and reason. Rows with `ip_case = FALSE` explain which other stay
overlapped the INTERPOLAR case and are outside the flowchart counts.
`uncertain` flags unassessable intervals. `otherwise_fas1` identifies excluded
cases that would otherwise qualify.

## Terminal ICD and OPS codes, dialysis and enteral nutrition

Assess ICD diagnoses during the hospital stay and OPS procedures from
hospital admission through the first qualifying MedA or the three-day cutoff.
For each question, a missing boundary or an end before the start counts as
missing. With a known window, no code counts as no.

For terminal status, count a case with recorded codes as missing if none
can be assessed. A blank field is not a recorded code. A malformed code
cannot establish terminal status. One assessable code suffices for N.
All OPS chapters use the same N. For each chapter, count a case in n once
if it has at least one terminal code in that chapter.

For dialysis and enteral nutrition, include every case with a known window
in N. A matching OPS prefix suffices for a yes even if the catalogue year
is unknown. Count all other cases in N as no.

## eGFR presence

Assess each time window separately. Count a case as missing only if either
boundary is unavailable or the end precedes the start. All other cases count
in N. A case counts once in n if at least one mapped eGFR result in the
window has a finite numeric value and a valid UCUM unit. No eGFR record or
only unusable results count as no.

The normal and abnormal rows require an assessable reference range. The fixed
threshold rows require a value convertible to the reference unit. Each case
counts once per applicable range, even if several measurements fall in it.

## Mean admission and discharge times across sites

For the hospital and first INTERPOLAR ward, interpret approved site means
in Berlin time. Weight each by its evaluable N and calculate on the UTC
timeline. The pooled standard deviation combines variation within and
between sites in days of 24 hours. If a site with positive N supplies a
missing, invalid or ambiguous time, the combined mean and standard deviation
remain unavailable for that row. The count is still reported.

## Cross-site medians

The proposed analysis for sheet 3, column J is under review in
[#1599](https://github.com/medizininformatik-initiative/INTERPOLAR/issues/1599#issuecomment-7886632622).
For each export version, source, study, FAS and expanded row, use the
evaluable N, Q1, median and Q3 of each analysis ward. Use the first folder
level to identify sites. Keep site totals separate from ward contributions.

Estimate standard errors with `metamedian::qe` (S2, `pool_studies = FALSE`).
Use the squared standard errors as sampling variances in `metafor::rma.mv`
with random intercepts for site and ward within site, REML and a 95% Wald
interval. When each site contributes a single ward, only the combined
variance is identifiable. Fit one random intercept per site. The displayed
weights are the row sums of the model weight matrix in percent.
The result estimates a common median from ward summaries. It cannot
recover the exact median of the individual hospital cases.

Contributions require an exact N of at least five and ordered quartiles
with Q1 below Q3. Flag ties between the median and one quartile.
Keep unusable contributions visible with their reason. Report a combined
estimate only when at least two sites contribute. Dates use the local
export's Excel day scale, with timestamps displayed in the project time zone.

## Multiple hospital admissions

N includes all cases in the selected group. For each case, count the
patient's other available hospital admissions up to and including the
first known IP entry. No other recorded admission counts as zero.
Missing Information is zero.

## Medication requests, laboratory results and diagnoses

Exclude medication requests with status `draft`, `cancelled` or
`entered-in-error` from historical ATC counts. Include valid orders that
were later suspended or stopped.

The shared laboratory loader excludes observations with status
`cancelled` or `entered-in-error`. Use the remaining observations
for LOINC presence, including observations with missing or unknown status.
In both time windows, the general LOINC block includes all laboratory records
with system `http://loinc.org` and a code matching `^[0-9]+-[0-9]$`. The
INTERPOLAR block restricts these records to the quantitative WP7 mapping.
Count each distinct source code once per case and criterion.

For ATC and LOINC counts through the first completed MedA, use the earliest
dated completed MedA in the first overnight INTERPOLAR stay. If none qualifies,
use 72 hours after ward entry. Discharge before this cutoff makes the period
unavailable. Count missing or invalid periods as Missing Information and exclude
them from N. Include a valid period with no qualifying codes in N with a count
of zero. LOINC counts for the entire hospital stay use discharge as their endpoint.

Both blocks use the same UCUM check. For normal or abnormal results, require
a finite numeric value and at least one usable reference limit from the
laboratory record. Convert limits to the measurement unit. A missing limit
unit inherits the measurement unit. If neither limit is usable or the lower
limit exceeds the upper one, the result cannot establish normality. The code
still counts for any other criterion it meets.

Exclude diagnoses with verification status `refuted` or `entered-in-error`
from the diagnosis load. Use all remaining interpretable ICD-10-GM diagnoses
for Charlson, including diagnoses without a recorded verification status.

## First overnight INTERPOLAR stay

Within each hospital case, use the earliest known INTERPOLAR contact that
crosses midnight in the configured time zone. The qualifying stay determines
the ward and entry time. A case without an overnight INTERPOLAR stay is ineligible.

Count cases with a known earlier INTERPOLAR contact that started and ended on
the same local calendar date. N includes cases where the answer is known. If
an earlier contact has an unknown or invalid end and no earlier same-day
contact is documented, count the case as Missing Information.

For Broad Consent, a contact with no hospital case reference can make the
first overnight stay uncertain if it could belong to the case and started
before or at the first linked overnight stay. A contact with a known start and
end on the same local calendar date does not make the selection uncertain.

## Algorithmic MRPs by first medication analysis timing

In each cohort workbook, report cases with at least one stored algorithmic MRP
and the total number of linked algorithmic MRPs in four time groups. Classify
the first completed MedA of the hospital case relative to the first overnight
INTERPOLAR stay and distinguish later contacts on and outside known
INTERPOLAR wards.

For case counts, N is all selected cases. A case without a matching first
MedA or without a linked MRP counts as no. Missing Information is zero.
For MRP totals, sum the linked MRPs across matching cases and display only
the sum. Include MRPs without a completed review. Apply the count masking rule
to both measures. Calculate the same measures for every FAS.
