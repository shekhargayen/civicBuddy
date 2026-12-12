# CivicBuddy – IEEE report

`CivicBuddy_IEEE_Report.tex` is an IEEE conference-format paper (IEEEtran,
two columns) describing the whole CivicBuddy project: app, backend and
security, release pipeline, backup and storage management, pilot survey
results and the evaluation of 10 garbage classifiers.

## Make the PDF on Overleaf (free)

1. Go to https://www.overleaf.com and sign in.
2. **New Project → Upload Project** → choose `CivicBuddy_IEEE_Report_overleaf.zip`.
3. Overleaf compiles it automatically (pdfLaTeX). If it doesn't, open
   `CivicBuddy_IEEE_Report.tex`, click **Recompile**.
4. **Download PDF** (icon next to Recompile).

## Files

| File | Content |
|---|---|
| `CivicBuddy_IEEE_Report.tex` | The paper (architecture diagram and accuracy chart are drawn in LaTeX) |
| `figures/backup_flowchart.png` | Backup & storage-management flow |
| `figures/survey_confusion.png` | Confusion matrices of the 10 models on survey photos |
| `CivicBuddy_IEEE_Report_overleaf.zip` | The two above, ready to upload |

Edit the author block (name, department, e-mail) at the top of the `.tex`
file if needed.
