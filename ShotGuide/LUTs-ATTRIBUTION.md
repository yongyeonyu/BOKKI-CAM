# ShotGuide curated LUTs — LUTSET0908

RELLUT1123: this record lives outside the `ShotGuide/LUTs` folder reference so it is not copied into the app.
The notice the app ships for the bundled OpenShot / FreshLUTs cubes is in `ShotGuide/OpenSourceNotices.txt`.
LUTNOCN1031: no look, file or identifier names a Chinese city; one source row below gives the page instead of its title.

Three unmodified 33-point Rec.709 cube files from OpenShot / FreshLUTs are still bundled (five originally).
Source revision: e8ba8ee612de185e744855869a4e4355a728e7a7
Source: https://github.com/OpenShot/openshot-qt/tree/e8ba8ee612de185e744855869a4e4355a728e7a7/src/colors
License: CC0 1.0, https://creativecommons.org/publicdomain/zero/1.0/
Only the UI display names differ; cube files are unchanged. LUTCITY1031: the app names them after cities —
golden_years_film "Rome", faded_memories "Havana", night_glow "Bangkok". LUTFINAL1031: `teal_punch.cube` (was "Maldives")
and `emerald_film.cube` (was "London") were removed — too close to the untouched picture and to other looks; the
rows below are kept as the record of the original set.

`summer_platform.cube` ("Seoul", LUTSUM1031) is not from that set: it is generated
in-house by `Scripts/generate_summer_platform_lut.py` (no third-party LUT data).
`hanoi_90s.cube` ("Hanoi") and `tokyo_street.cube` ("Tokyo"), LUTHK1031, are likewise
generated in-house by `Scripts/generate_hanoi_tokyo_luts.py`.
`hero_cinema.cube` ("Los Angeles") and `pirate_gold.cube` ("Paris"), LUTBB1031, are generated
in-house by `Scripts/generate_blockbuster_luts.py`.
`oslo_fjord.cube` ("Oslo", LUTNOR1031) is generated in-house by `Scripts/generate_oslo_lut.py`
(tuned on Norway fjord reference photos; no third-party LUT data).
`copenhagen_blossom.cube` ("Copenhagen", LUTCPH1031) is generated in-house by
`Scripts/generate_copenhagen_lut.py` (tuned on Copenhagen cherry-blossom reference photos).

# LUT Authors

These LUTs are provided courtesy of freshluts.com and their community of creators. 
All entries are released under Creative Commons CC0, so you’re free to use and adapt them in your project 
without attribution (though a link back to freshluts.com is appreciated). Many thanks to everyone who shared their 
work and made this collection possible.

Each LUT has been given a clear, user-friendly name and reorganized into logical folders to make finding the 
perfect look effortless. Below are the original LUT files which are included in OpenShot.

| ID   | Author                 | Name                               | Gamma   | Color    | Key      | Style             | Page                                   | Mapped                         | Category                |
|------|------------------------|------------------------------------|---------|----------|----------|-------------------|----------------------------------------|--------------------------------|-------------------------|
| 276  | pushpak dsilva         | cinematic green                    | Rec 709 | Magenta  | Neutral  | Film emulation    | https://freshluts.com/luts/276         | emerald_film.cube              | Film Stock & Vintage    |
| 269  | Andy                   | Cinematic for Flog                 | Rec 709 | Teal     | Neutral  | Blockbuster       | https://freshluts.com/luts/269         | teal_cinema.cube               | Cinematic & Blockbuster |
| 285  | tjtop                  | TEAL LOOK FOR REC 709 V2           | Rec 709 | None     | Neutral  | Blockbuster       | https://freshluts.com/luts/285         | teal_punch.cube                | Teal & Orange Vibes     |
| 148  | SHAAM WORX             | SONY LOW LIGHT URBAN               | Rec 709 | Blue     | Low Key  | Film emulation    | https://freshluts.com/luts/148         | city_night_film.cube           | Dark & Moody            |
| 219  | Andy                   | CINEMA 3                           | Rec 709 | Warm     | Neutral  | Blockbuster       | https://freshluts.com/luts/219         | warm_cinema.cube               | Cinematic & Blockbuster |
| 282  | tjtop                  | Wonder Woman Look (New ..          | Rec 709 | None     | Neutral  | Blockbuster       | https://freshluts.com/luts/282         | heroic_cinema.cube             | Cinematic & Blockbuster |
| 297  | tjtop                  | TEAL HORROR REC709 V1 (..          | Rec 709 | Teal     | Low Key  | Horror / Dark     | https://freshluts.com/luts/297         | teal_horror.cube               | Dark & Moody            |
| 274  | Alexander Barrels      | Relatives                          | Rec 709 | Orange   | Neutral  | Teal - Orange     | https://freshluts.com/luts/274         | sunset_orange.cube             | Teal & Orange Vibes     |
| 945  | kosala                 | COOL and soft                      | Rec 709 | None     | Neutral  | fresh             | https://freshluts.com/luts/945         | cool_haze.cube                 | Dark & Moody            |
| 212  | Andy                   | TEAL-ORANGE for Flog               | Rec 709 | Warm     | Neutral  | Blockbuster       | https://freshluts.com/luts/212         | teal_&_orange_cinema.cube      | Cinematic & Blockbuster |
| 1403 | Oskar                  | Kold (Sam Kolder)                  | Rec 709 | Warm     | Low Key  | Cinematic/Dark    | https://freshluts.com/luts/1403        | cold_shadows.cube              | Dark & Moody            |
| 107  | sagi hershkovich       | powerful cold                      | Rec 709 | Blue     | Low Key  | Blue shadows      | https://freshluts.com/luts/107         | icy_drama.cube                 | Dark & Moody            |
| 596  | SHAAM WORX             | ROYALS                             | Rec 709 | Green    | High Key | Drama             | https://freshluts.com/luts/596         | mystic_emerald_drama.cube      | Dark & Moody            |
| 31   | Alex Jordan            | Film 0987                          | Rec 709 | Brown    | Neutral  | Film emulation    | https://freshluts.com/luts/31          | classic_film.cube              | Film Stock & Vintage    |
| 336  | kishan                 | Retro Red                          | Rec 709 | Blue     | Low Key  | Retro             | https://freshluts.com/luts/336         | retro_red_shadows.cube         | Dark & Moody            |
| 52   | Alex Jordan            | Memories                           | Rec 709 | Green    | Neutral  | Faded             | https://freshluts.com/luts/52          | faded_memories.cube            | Film Stock & Vintage    |
| 217  | Andy                   | CARIBE                             | Rec 709 | Warm     | Neutral  | Teal - Orange     | https://freshluts.com/luts/217         | tropical_teal.cube             | Teal & Orange Vibes     |
| 157  | SHAAM WORX             | WOODEN GOLD                        | Rec 709 | Warm     | Low Key  | Film emulation    | https://freshluts.com/luts/157         | golden_wood_film.cube          | Film Stock & Vintage    |
| 1440 | Revirssab              | Rec.709 Film Look                  | Rec 709 | None     | Neutral  | Film emulation    | https://freshluts.com/luts/1440        | standard_film.cube             | Film Stock & Vintage    |
| 165  | SHAAM WORX             | SPY IN THE NIGHT                   | Rec 709 | Blue     | Low Key  | Horror / Dark     | https://freshluts.com/luts/165         | spy_night.cube                 | Dark & Moody            |
| 1660 | M.Fahri                | M.Fahri Photo - 400h               | Rec 709 | Warm     | Neutral  | Film emulation    | https://freshluts.com/luts/1660        | vintage_400_film.cube          | Film Stock & Vintage    |
| 11   | Alex Jordan            | Colorful 0209                      | Rec 709 | Blue     | High Key | Colorful          | https://freshluts.com/luts/11          | color_pop.cube                 | Vibrant & Colorful      |
| 1053 | jackofalltrades        | "Era" - Inspired by the..          | Rec 709 | Brown    | Low Key  | Cinematic/Dark    | https://freshluts.com/luts/1053        | noir_era.cube                  | Dark & Moody            |
| 218  | Andy                   | CINEMA 2                           | Rec 709 | Cool     | Neutral  | Blockbuster       | https://freshluts.com/luts/218         | cool_cinema.cube               | Cinematic & Blockbuster |
| 155  | SHAAM WORX             | DROP GREEN ON IT                   | Rec 709 | Green    | Neutral  | Film emulation    | https://freshluts.com/luts/155         | green_film_pop.cube            | Film Stock & Vintage    |
| 1162 | vannoeun               | Warm Correction Styles             | Rec 709 | Warm     | High Key | Cinematic/Dark    | https://freshluts.com/luts/1162        | warm_correction.cube           | Utility & Correction    |
| 357  | maisayantan            | Night Glow (Enhanced Bl..)         | Rec 709 | Cool     | Low Key  | Blue shadows      | https://freshluts.com/luts/357         | night_glow.cube                | Dark & Moody            |
| 46   | Alex Jordan            | Highlights Protection              | Rec 709 | Blue     | Neutral  | Protect highlights| https://freshluts.com/luts/46          | protect_highlights.cube        | Utility & Correction    |
| 715  | Crizo                  | @crizomzeyahke                     | Rec 709 | Warm     | High Key | Colorful          | https://freshluts.com/luts/715         | warm_pop.cube                  | Vibrant & Colorful      |
| 213  | Andy                   | CINEMA                             | Rec 709 | Blue     | Neutral  | Cinematic light   | https://freshluts.com/luts/213         | dreamy_cinema.cube             | Cinematic & Blockbuster |
| 359  | Joas Fickenscher       | Nikon Z6 contrast based..          | Rec 709 | None     | Neutral  | Colorful          | https://freshluts.com/luts/359         | photo_contrast.cube            | Vibrant & Colorful      |
| 166  | SHAAM WORX             | DIRECTIONS                         | Rec 709 | Green    | Low Key  | Drama             | https://freshluts.com/luts/166         | woodland_drama.cube            | Dark & Moody            |
| 2426 | Gina                   | (city title, see page)             | Rec 709 | Teal     | Neutral  | Cinematic light   | https://freshluts.com/luts/2426        | city_neon_cinema.cube          | Cinematic & Blockbuster |
| 178  | SHAAM WORX             | HLG BOSS                           | Rec 709 | Red      | Low Key  | Blockbuster       | https://freshluts.com/luts/178         | bold_red_cinema.cube           | Cinematic & Blockbuster |
| 153  | SHAAM WORX             | GREEN VINTAGE                      | Rec 709 | Green    | Low Key  | Film emulation    | https://freshluts.com/luts/153         | vintage_green_film.cube        | Film Stock & Vintage    |
| 160  | SHAAM WORX             | DENOISER SIMPLE                    | Rec 709 | None     | Neutral  | Film emulation    | https://freshluts.com/luts/160         | clean_&_denoise.cube           | Utility & Correction    |
| 60   | Alex Jordan            | Orange Dark 4                      | Rec 709 | Orange   | Neutral  | Adventure         | https://freshluts.com/luts/60          | dark_orange_film.cube          | Film Stock & Vintage    |
| 539  | Crizo                  | @crizomzeyahke                     | Rec 709 | Warm     | Neutral  | Cinematic light   | https://freshluts.com/luts/539         | sunlit_cinema.cube             | Cinematic & Blockbuster |
| 227  | Andy                   | OLD WEST                           | Rec 709 | Warm     | Neutral  | Teal - Orange     | https://freshluts.com/luts/227         | western_sunset.cube            | Teal & Orange Vibes     |
| 706  | InAvision              | BC Darkum                          | Rec 709 | Warm     | High Key | Drama             | https://freshluts.com/luts/706         | dramatic_warmth.cube           | Dark & Moody            |
| 169  | SHAAM WORX             | FIRST DATE                         | Rec 709 | Red      | Low Key  | Blockbuster       | https://freshluts.com/luts/169         | romantic_cinema.cube           | Cinematic & Blockbuster |
| 66   | Alex Jordan            | Red Day 01                         | Rec 709 | Red      | Neutral  | Film emulation    | https://freshluts.com/luts/66          | red_film.cube                  | Film Stock & Vintage    |
| 1015 | jackofalltrades        | Golden Years                       | Rec 709 | Warm     | Neutral  | Vintage           | https://freshluts.com/luts/1015        | golden_years_film.cube         | Film Stock & Vintage    |
| 1247 | Antony Eliezer         | LUNA COLOR RD                      | Rec 709 | Orange   | Neutral  | Teal - Orange     | https://freshluts.com/luts/1247        | moonlight_orange.cube          | Teal & Orange Vibes     |
| 2046 | vannoeun               | warm to cool                       | Rec 709 | Cool     | Neutral  | Colorful          | https://freshluts.com/luts/2046        | warm_to_cool.cube              | Vibrant & Colorful      |
| 1349 | vannoeun               | cute color valentine's ..          | Rec 709 | Magenta  | High Key | Colorful          | https://freshluts.com/luts/1349        | valentine_pop.cube             | Vibrant & Colorful      |
| 998  | Cesar Visuals          | Roast Meat Cinema 709              | Rec 709 | Warm     | Neutral  | Film emulation    | https://freshluts.com/luts/998         | warm_roast_film.cube           | Film Stock & Vintage    |
| 682  | vannoeun               | Teal-orange(Lut)                   | Rec 709 | None     | Neutral  | Teal - Orange     | https://freshluts.com/luts/682         | signature_teal_&_orange.cube   | Teal & Orange Vibes     |
| 75   | Alex Jordan            | Low key 01                         | Rec 709 | Yellow   | Low Key  | Film emulation    | https://freshluts.com/luts/75          | low_key_film.cube              | Film Stock & Vintage    |
| 159  | SHAAM WORX             | ELEGANCE SONY ALPHA SER..          | Rec 709 | Blue     | Low Key  | Blockbuster       | https://freshluts.com/luts/159         | elegant_dark_cinema.cube       | Cinematic & Blockbuster |

## Bundled file integrity

- `emerald_film.cube` SHA-256 `39ada29cc5888c0a59ddcf9627254e819a28e216ee2a5503dad05c0da45783ef`
- `faded_memories.cube` SHA-256 `776b0eec61b3508827ad47ccbce9b36598ab80c1e5103358507750de32d7ac95`
- `golden_years_film.cube` SHA-256 `34de1170977a69088cb31fb16db756df5ec4747d46aa627d26b34a14356dc9d6`
- `night_glow.cube` SHA-256 `aa0abdfa876a5246a3c00796da1593196dcac071d43d2916c0af4c8d21549662`
- `teal_punch.cube` SHA-256 `b1323d428e161b558e7e2f57b6d33b02ef8806f178b521107ccaa4c543fcb498`

## Integration

Apple Default remains the identity option. These five presets replace the old channel-multiplier Warm/Cool/Contrast looks. Removed built-in identifiers use the existing identity fallback; user-imported cubes remain untouched. The existing LUT intensity, thumbnails, preview and saved-media renderer are reused. LUT selection does not change orientation, crop or sensor configuration. No film-grain or halation simulation is implied by these color transforms.

`berlin_gray.cube` ("Berlin", LUTGRAY1031) is generated in-house by `Scripts/generate_berlin_lut.py`
(only red, yellow, green and blue kept; everything else neutral grey). No third-party LUT is used, so it carries no licence terms.

`prague_dusk.cube` ("Prague", LUTPRG1031) and `singapore_neon.cube` ("Singapore", LUTSGP1031) are generated
in-house by `Scripts/generate_prague_lut.py` and `Scripts/generate_singapore_lut.py`, tuned by eye against
reference stills the user supplied (no pixels or LUTs taken from them). No third-party LUT is used.

`helsinki_blue.cube` ("Helsinki", LUTBLU1031) is generated in-house by `Scripts/generate_helsinki_lut.py`
(cold, icy balance with the blue family emphasised). No third-party LUT is used.

LUTWORLD1031: `reykjavik_mono`, `istanbul_sepia`, `budapest_bleach`, `dublin_green`, `santorini_airy`,
`stockholm_night`, `amsterdam_cross`, `bali_infrared`, `dubai_cyber`, `marrakech_desert` and
`barcelona_kodachrome` (.cube) are generated in-house by `Scripts/generate_world_luts.py`. No third-party LUT data.
LUTFINE1031: the in-house looks were re-tuned so no two looks sit close together; the five OpenShot/FreshLUTs
CC0 cubes above are still unmodified.

`sydney_print.cube` ("Sydney", LUTPRINT1101) is generated in-house by `Scripts/generate_sydney_lut.py`: a limited-ink
screen-print look. Its ink colours were sampled from poster images the user supplied (colour values only, no pixels
or LUTs taken from them). No third-party LUT is used.

LUTFINAL1031: `maldives_vivid.cube` ("Maldives", vivid Velvia-style landscape) and `vienna_duotone.cube` ("Vienna", navy →
apricot duotone) replace the two removed cubes; both are generated in-house by `Scripts/generate_world_luts.py`.

`sokcho_backlight.cube` and `sokcho_backlight_back.cube` ("Sokcho", LUTSOKCHO1130) are one look with two tables
(`CameraLUTSplit`): the first is the look's own table (the subject), the second the table for what is behind the
subject; the second is not a look of its own. Both were fitted in-house from one before/after photo pair the user
supplied (their own photo and their own edit): a luminance curve, a tint per brightness band and a chroma gain, plus a
smoothed 3D remainder, fitted once inside the subject and once outside it. Colour values only; no pixels and no
third-party LUT are in the files. The fitting scripts are not in the repository (they read the user's photos).
