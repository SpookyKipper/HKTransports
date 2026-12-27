<p align="center">
  <img src="assets/images/logo.png" width="104" alt="HKTransports icon">
</p>

<h1 align="center">HKTransports</h1>

<p align="center">
  The most detailed Hong Kong transport app, providing ETA, timetables, routes, stations, maps, notices and interchange information for public transport in Hong Kong.
</p>

<center>

中文版本請看 [README.md](README.md)
</center>


# Features

- 🌟️ Beautiful UI: Uses latest Material 3 Expressive Guidelines, Dynamic Colors, and Light/Dark Mode. 
- 🌟️ Detailed Info: Connects to proprietary API endpoints to provide info not available via open API
- ✅ Pin routes and stations to the top of the screen to view multiple ETAs at once
- ✅ Organize your favorite routes into groups for easy access
- ✅ Bilingual support (English and Chinese)
- ✅ Vector Map for high-resolution map display
- ✅ Enable location services to quickly find nearby stations and routes
- ✅ Traffic News

| Feature | KMB/LWB | Citybus | NLB | GMB | MTR Bus | MTR/LightRail | Ferry
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| ETA: Arrival Time | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | 
| ETA: Scheduled Status | ✅ | ✅* | ✅ | ✅ | ✅ | ❌️ | ✅ |
| ETA: Regular/Normal Departure Note | ✅* | ✅* | ✅ | ❌️ | ❌️ | ❌️ | ❌️ | 
| ETA: Bus slow | ✅ | ✅* | ✅ | ✅ | ✅ | ❌️ | 🟡 |
| ETA: Bus-to-stop distance | ✅* | ✅* | ❌️ | ❌️ | ❌️ | ❌️ | ❌️ | 
| RT: Route fare | ✅ | ✅ | ✅ | 🟡️ | 🟡 | ❌️ | ✅ |
| RT: Two-way section fare^ | ✅* | ✅* | ✅* | ✅ | --- | ❌️ | ❌️ | 
| RT: JoyYou Card Fare | ✅ | ✅ | ❌️ | ✅ | ✅ | ❌️ | ✅ | 
| RT: Map Display | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | 
| RT: Estimated Journey Time | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | 
| RT: Route Timetable | ✅ | ✅ | 🟡️/✅* | ✅ | 🟡️ | ❌️ | ✅ | 
| RT: Route Notices | ✅* | ✅* | ✅* | ❌️ | ❌️ | ❌️ | ❌️ |
| RT: Route Names | ❌️ | ✅* | ✅* | ❌️ | ❌️ | ❌️ | ❌️ |
| RT: Route Remarks | --- | ✅* | ✅* | --- | --- | --- | --- |
| RT: Special Depatures/Branches | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | --- |
| RT: Special Descriptions | ✅* | ✅* | ❌️ | ❌️ | --- | --- | --- |
| RT: Interchange Discounts | ✅* | ✅* | ❌️ | ❌️ | ❌️ | ❌️ | ❌️ |
| STN: Station Notices | --- | ✅* | --- | --- | --- | --- | --- |
| STN: Station Extended Names | ✅* | ✅* | ✅* | ❌️ | ❌️ | ❌️ | --- |
| STN: Same-stop routes | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ❌️ |
| STN: Platform/Code | ✅ | ❌️ | ❌️ | ❌️ | ❌️ | ✅ | ❌️ |
| MISC: Wheelchair availability | ✅(2x) | --- | ✅ | --- | --- | --- | --- |
| MISC: Solar Bus | ✅* | ❌️ | ❌️ | --- | ❌️ | --- | --- |
| MISC: Capacity Status | ✅* | ❌️ | ❌️ | ❌️ | ❌️ | ❌️ | ❌️ | 

\* indicates need to turn on proprietary API in settings<br>
GMB: Main pages do not provide section fare info (See below for how to check)<br>
MTR Bus: Some routes have timetable and fare info<br>
NLB: Some routes have timetable info in Open API, use proprietary for full coverage.<br>
\^ Two-way short-haul section fare:<br>
&nbsp;&nbsp;\- KMB/LWB: Route Properties -> Notices -> Octopus and E-Payment Section Fare<br>
&nbsp;&nbsp;\- Citybus: Route Properties -> Remarks "Short-haul Section Fare"<br>
&nbsp;&nbsp;\- GMB: Route Properties -> Timetable -> GMB "Faretable"<br>
&nbsp;&nbsp;\- NLB: Route Properties -> Notices -> Faretable (only for some routes)

## Installing
### 1. F-Droid (Recommended)
**https://repo.spookysrv.com/fdroid/repo/**

Add this repository in your F-Droid Client. App updates will be pushed via F-Droid automatically. <br>
We recommend using the latest version of F-Droid 2.0
Download F-Droid: https://f-droid.org/

### 2. APK Sideload
Get the latest APK from releases:

**https://github.com/SpookyKipper/HKTransports/releases**

New updates will be notified in app, please update manually.<br>
You may also use update trackers like Obtainium.

## Building

To build APKs, use:

```sh
./buildRelease.sh full
./buildRelease.sh foss
./buildRelease.sh gplay
```

- full - all app features
- foss - reproducible builds from GitHub, KMB proprietary ETA stripped, for future use. Still connects to non-free network services tho.
- gplay - for future use

Defaults flavor to `full`。

Output: `build/app/outputs/flutter-apk/HKTransports-v<Version>-<flavor>.apk`

## License
This app is licensed under GPL-3 [LICENSE](LICENSE)。<br>
Dependencies and data sources licenses are shown in app settings -> Credits -> Open Source Licenses
