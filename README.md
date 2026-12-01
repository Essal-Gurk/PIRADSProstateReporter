# Prostate MRI Reporter

Prostate MRI Reporter v0.85.2 is a Swift plugin for testing structured prostate MRI reporting workflows in IsiX DICOM Viewer. It calculates draft PI-RADS v2.1 categories from manually entered findings and sequence scores. It does not interpret MRI images.

## Intended use and regulatory status

**Research and development prototype for non-clinical evaluation.** Use synthetic or appropriately de-identified studies for testing. Do not use this release for patient diagnosis, treatment decisions, monitoring, or clinical report sign-off. The software tests described below do not establish clinical performance.

- **European Union.** This project makes no claim of CE marking under Regulation (EU) 2017/745 (MDR). Qualification as medical device software and classification depend on the intended purpose and the software functions. For a proposed diagnostic or therapeutic use, assess the applicable MDR requirements, including Annex VIII, Rule 11 where relevant, before deployment. [EU Medical Device Regulation](https://eur-lex.europa.eu/eli/reg/2017/745/oj/eng)
- **United States.** This project makes no claim of FDA clearance, authorization or approval. Assess the intended use and each software function under applicable FDA requirements before clinical deployment. Research labeling and manual data entry alone do not establish a regulatory exemption. [FDA guidance on device software functions](https://www.fda.gov/regulatory-information/search-fda-guidance-documents/policy-device-software-functions-and-mobile-medical-applications) · [FDA guidance on clinical decision support software](https://www.fda.gov/regulatory-information/search-fda-guidance-documents/clinical-decision-support-software)

## Features

- Study-specific drafts for up to four lesions with PSA, prostate volume, PSA density, T2, DWI and DCE scores, PI-RADS calculation, manual override and consistency checks.
- Interactive axial sector maps for base, mid gland and apex in radiological orientation. A lesion can cover multiple sectors and levels, and freehand contours can be drawn, moved or removed.
- Viewer ROI links, one combined DICOM key image per lesion, and comparison with previously saved Reporter projects. Imported lesions require reassessment on the current study.
- PDF export with optional marked sector map, lesion table and image appendix. An available combined key image takes precedence over separate ROI images in that lesion's appendix. Open its series before exporting.
- DOCX export with three built-in layouts and support for custom Word templates, plus UTF-8 plain-text export. The PDF uses the standard Reporter layout. The sector map and image appendix are PDF features in this version.
- The saved PDF can optionally be linked in the current study's IsiX report field if that field is empty. The link depends on the local file path. Export as a DICOM Encapsulated PDF object is pending.
- Ten selectable interface languages. The scoring reference criteria are available in German and English.

## Build and install

Use an Apple Silicon Mac with macOS 15 or later, Xcode, and the IsiX distribution that supports external plugins. The plugin targets IsiX 6.1.1 and IsiXPluginKit API version 1. Download the matching SDK from the [official IsiX 6.1.1 release](https://github.com/ThalesMMS/IsiX-DICOM-Viewer-macOS/releases/tag/v6.1.1).

```bash
./test.sh
./build.sh /path/to/IsiXPluginKit-SDK-6.1.1.zip
```

An extracted SDK directory containing `IsiXPluginKit.framework` also works. The build produces an ad-hoc-signed arm64 plugin under `.build/`. Quit IsiX, run `./install.sh` and restart IsiX. Open a 2D study and choose **Plugins → Report → Prostate MRI Reporter**. The installer copies the plugin to `~/Library/Application Support/IsiX/Plugins/`.

The source checkout builds with a schematic axial map and text-only scoring guides. The original overview artwork and MRI example images are optional local resources with separate redistribution requirements. If you have permission to use them, place the compatible SVG at `Resources/PI-RADS-sector-reference.svg` and the matching PNG examples under `Resources/ScoreGuides/` before building. The SDK, binaries and these optional resources are outside the tracked source.

## Word templates

Open the export section and choose a built-in layout, import a `.docx`, or select **Open templates folder**. Custom templates are loaded from `~/Library/Application Support/ProstateMRIReporter/Templates/`. Use normal Word text for placeholders in paragraphs, table cells, headers or footers. **Check data fields** identifies unknown placeholders and unavailable values.

| Placeholder | Value |
| --- | --- |
| `{{patient.name}}` | Patient name |
| `{{patient.birth_date}}` | Date of birth |
| `{{patient.id}}` | Patient ID |
| `{{patient.sex}}` | Patient sex as stored in DICOM |
| `{{study.date}}` | Study date |
| `{{study.description}}` | Study description |
| `{{study.accession_number}}` | Accession number |
| `{{study.id}}` | Study ID |
| `{{referring_physician.name}}` | Referring physician |
| `{{performing_physician.name}}` | Performing physician |
| `{{institution.name}}` | Institution |
| `{{report.text}}` | Draft report text |
| `{{report.lesion_table}}` | Plain-text lesion summary, one line per lesion |

## Verification and data handling

`./test.sh` exercises localization, score and sector logic, project state, DOCX placeholder replacement, PDF pagination, and the key-image-to-ROI fallback with synthetic data. Viewer navigation and study-report linking require integration testing in IsiX.

The plugin stores drafts locally per Study Instance UID. Exports can contain patient identifiers and image pixels. Keep studies, exported reports, screenshots, local databases and templates containing patient information out of Git and issue attachments.

<img width="1500" height="986" alt="Bildschirmfoto 2026-12-01 um 14 11 07" src="https://github.com/user-attachments/assets/1bc5ade4-20f8-4c6c-97cf-c11f4e8e9624" />
<img width="1497" height="984" alt="Bildschirmfoto 2026-12-01 um 14 11 23" src="https://github.com/user-attachments/assets/f8a3b029-e013-496f-93b6-7251da928fee" />
<img width="1499" height="1074" alt="Bildschirmfoto 2026-12-01 um 14 11 45" src="https://github.com/user-attachments/assets/584b9116-7189-4297-8bd4-0369bba3a1bb" />
<img width="1497" height="1072" alt="Bildschirmfoto 2026-12-01 um 14 12 07" src="https://github.com/user-attachments/assets/a44e6fdd-2392-435a-a777-a17b5499f119" />
