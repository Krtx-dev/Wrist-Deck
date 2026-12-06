# Security model

WristDeck lets another device control this Mac, so the design assumes the local network is not trusted.

## Goals
1. Only Watches the user explicitly approved can trigger anything.
2. An approved Watch can only trigger actions configured **on the Mac**. Nothing received over the network is executed as code, a command line, a path or a shortcut definition.
3. Captured traffic cannot be replayed, and modified traffic is rejected.
4. The user can stop everything immediately.

## Pairing
1. The Mac generates a random 6-digit code (`SystemRandomNumberGenerator`). It is valid for **120 s**, accepts **5** wrong attempts before locking, and is consumed by the first valid proof.
2. The Watch generates an ephemeral **Curve25519** key pair and a 16-byte nonce, and sends `HMAC-SHA256(SHA256("wristdeck-pair-code-v1:" + code), deviceID ‖ publicKey ‖ nonce)` as proof of the code.
3. The Mac verifies the proof in constant time and replies with its own ephemeral public key and nonce.
4. Both derive
   - `sessionKey = HKDF-SHA256(ECDH, salt = clientNonce ‖ serverNonce, info = "wristdeck-session-v1:" + code)`, 32 bytes
   - a 6-digit **short authentication string** (SAS) from `HKDF(ECDH, info = "wristdeck-sas-v1")`.
5. Both devices display the SAS. The Mac's approval dialog asks the user to approve only if the codes match.
6. The Watch polls `/v1/pair/status` with requests signed by the candidate key, which proves it holds the key. On approval the Mac stores the key in the **Keychain** (`com.wristdeck.mac.paired-watches`) and the Watch stores its credentials in its Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).

### Why the SAS matters
A 6-digit code can be brute-forced offline by someone who captures the pairing request. Such an attacker could try to pair in parallel, or sit in the middle. They cannot make the SAS match on both screens without knowing both ECDH secrets. **Comparing the SAS is the actual protection against an active attacker on the network.** The code mainly prevents casual, unsolicited pairing prompts. The code's single use, short lifetime and the explicit approval dialog reduce the attack window further.

## Request authentication
Each request after pairing carries:

```
X-WD-Device:    device identifier
X-WD-Time:      milliseconds since 1970 (Watch clock + offset from hello)
X-WD-Nonce:     16 random bytes, base64
X-WD-Signature: HMAC-SHA256(sessionKey, METHOD \n PATH \n TIME \n NONCE \n SHA256(body))
```

The Mac rejects requests that have:
- an unknown device, or a device whose Keychain key is missing (`notPaired`)
- a bad signature (`invalidSignature`)
- a timestamp more than 90 s from the Mac's clock (`clockSkew`)
- a nonce already seen within the window (`replayDetected`). Nonces are recorded only *after* the signature is verified, so unauthenticated traffic cannot fill the cache.

Inside an authenticated batch, per-session sequence numbers are checked again by the router to suppress duplicates. Stale events are discarded.

Responses carry `X-WD-Response-Signature = HMAC(sessionKey, "response" \n requestNonce \n status \n SHA256(body))`. The Watch rejects unsigned or mis-signed success responses, so a spoofed server cannot feed it configuration.

## Network exposure
- The listener accepts TCP on all interfaces but immediately returns **403** to peers outside loopback, RFC 1918, link-local and IPv6 ULA/link-local ranges.
- Bounded header (8 KB) and body (128 KB) sizes, no chunked encoding, at most 16 connections, a 30 s idle timeout, and 80 requests per second per device.
- `GET /v1/health` is the only unauthenticated read and exposes no sensitive data.

## Transport encryption (limitation)
The transport is **plain HTTP with HMAC authentication**. It provides integrity and authenticity but **not confidentiality**. Someone on the same network can observe which button IDs and gestures you send, and the labels in the Watch configuration. No passwords, keys or file paths are transmitted. The session key is never sent.

TLS was not used because the Mac would need a self-signed certificate that the Watch pins, and `URLSession` on watchOS only allows custom trust evaluation through delegate challenge handling, which has not been validated on hardware yet. The Watch's App Transport Security exception is limited to **`NSAllowsLocalNetworking`**, not `NSAllowsArbitraryLoads`. A future version can add certificate pinning on the same protocol.

## Execution safety
- The Watch sends only input payloads (`button(id:)`, `crown(delta:)`, …). The router looks the button ID up in the **active local profile**. Unknown IDs are rejected.
- `runScript` references an entry in a local allowlist by UUID. Scripts are added only through a file picker plus a confirmation dialog on the Mac, and run directly via `Process` with fixed arguments (no shell). Each run asks for confirmation unless the user turns that off for that script.
- `lockScreen`, scripts and any action marked “Always ask” show a confirmation dialog on the Mac. The Watch request is never held open waiting for it. Only one confirmation can be pending at a time, and a pause cancels execution after confirmation.
- Sensitive actions cannot be bound to the Crown.
- Input is ignored while blocked apps are frontmost (Keychain Access, Passwords, 1Password and Bitwarden by default).
- **Pause**: toolbar button, menu bar, the global Carbon hotkey (no Accessibility needed), the `Pause All` action, or the Watch's *Stop All Mac Input*. Resume is only possible on the Mac.

## Privacy
- No analytics, telemetry, accounts or network calls other than Watch ⇄ Mac on the local network.
- Motion data is processed in memory and never stored or transmitted. Only the calibrated neutral pose (one quaternion) is saved in `UserDefaults`.
- The diagnostic log is kept in memory only, capped at 500 entries, and can be cleared at any time.
- Settings and profiles: `~/Library/Application Support/WristDeck/`. Paired-device names: `devices.json`. Keys: Keychain.
