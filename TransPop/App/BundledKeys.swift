import Foundation

/// Every key written into TransPop's code. This file is the only place in the repository for them
/// (CLAUDE.md): a key of another service, if one is ever needed, goes here too, with the same notes.
///
/// For each key: where it comes from, what uses it, what happens when it stops working, and how to
/// update it. The repository is public, so these keys are public too.
nonisolated enum BundledKeys {
    /// Google's key for its own Translate browser extension, used for `translate-pa.googleapis.com`.
    ///
    /// - **Source:** Google Translate for Chrome (Chrome Web Store id `aapbdbdomjkkjkaonfhkkikfgjllcleb`),
    ///   version 2.0.18, function `getApiKey()` in `bubble_compiled.js`, read 2026-12-09. The same
    ///   key serves the extension's text-to-speech and language list requests.
    /// - **Used by:** `TranslatePaEndpoint` (`/v1/translate` with `params.client=gtx`), for
    ///   translations and dictionary data. It works on that path only: `/v1/translateHtml` refuses it.
    /// - **Not TransPop's key:** Google issued it to its extension. Using it from another client is
    ///   outside the terms of any public Google API (decided by the user, 2026-12-09). Google can
    ///   change, restrict or block it at any time. GitHub may report it to Google, as the key matches
    ///   its Google API key pattern.
    /// - **When Google rejects it** (HTTP 401/403, or 400 naming the key): `GoogleEngine` uses the
    ///   key-less gtx endpoint for a week or until TransPop restarts; translations go on with the
    ///   older model.
    /// - **To update it:** download the extension's current package
    ///   (`https://clients2.google.com/service/update2/crx?response=redirect&prodversion=131.0&acceptformat=crx2,crx3&x=id%3Daapbdbdomjkkjkaonfhkkikfgjllcleb%26uc`),
    ///   unzip it (`unzip` reads the CRX after its header), find `getApiKey(){return"…"}` in its
    ///   scripts, check it with `--selftest-google-endpoint translate-pa "Apple company"`, then
    ///   update the value, the version and date above, and DESIGN.md → "Google `translate-pa` endpoint".
    static let googleTranslateExtension = "AIzaSyDLEeFI5OtFBwYBIoK_jj5m32rZK5CkCXA"
}
