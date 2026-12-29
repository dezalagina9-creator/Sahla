# Sahla Gateway — camera integration contract

> Status: implementation contract, not a running gateway binary. The web application currently registers cameras and displays gateway-generated events. Live video, device discovery and AI inference are not active until a gateway is installed and paired.

## Topology
- Install one gateway service on a small always-on Linux computer inside each branch LAN.
- Cameras and DVR/NVR remain on a private camera VLAN. Prefer wired Ethernet/PoE; Wi-Fi is supported only where the camera vendor and LAN provide stable multicast/unicast connectivity.
- The gateway initiates an outbound TLS connection to Sahla. Do not expose RTSP, ONVIF, DVR web ports, SSH or gateway admin ports to the public internet.
- The gateway reads RTSP/ONVIF streams locally and talks to DVR/NVR using the vendor-supported API/SDK for channel listing, playback search and playback control.
- Video recording remains on the DVR/NVR disk. Sahla stores event metadata and optional short evidence images only when the branch owner enables that policy.

## Pairing and device enrollment
1. Create a gateway enrollment token in the branch owner console. Tokens must be one-time, short-lived and scoped to one tenant and branch.
2. The gateway exchanges the token over TLS and receives a revocable device identity/certificate.
3. The gateway sends heartbeat, version, capabilities and health metrics. It must never upload camera passwords.
4. A camera is enrolled with a local address, protocol, channel and a secret reference. Credentials are stored in the gateway's OS secret store; the browser receives only the secret reference.
5. Run ONVIF discovery on the local subnet only after the branch administrator explicitly starts discovery. Show discovered devices and require confirmation before adding any camera.
6. Validate stream reachability locally, then report online/offline/error to Sahla.

## Event envelope
The gateway sends authenticated, signed events with:
- tenant_id, branch_id, camera_id and gateway_id
- event_type, severity, confidence, occurred_at and model_version
- summary and evidence_ref (short-lived, access-controlled reference; never a public raw DVR URL)
- idempotency_key to prevent duplicate notifications

Sahla verifies gateway identity, branch ownership, timestamp tolerance and idempotency before accepting an event. The browser client must not be allowed to create surveillance events directly. Review actions are audited with reviewer identity and timestamp.

## Detection policy
AI detections are alerts for human review, not proof of wrongdoing. Calibrate confidence thresholds per camera and use a cooldown/deduplication window. For suspected theft, alert a designated security supervisor with a still frame only where lawful and authorized; do not automatically accuse or punish a person. Configure retention, access logs, signage, and privacy masking. Avoid face recognition and identity inference by default.

## Playback and storage
- Live preview is proxied by the gateway using an authenticated short-lived session; never expose RTSP credentials or a direct camera URL to the browser.
- Playback requests specify camera/channel and a time range. The gateway uses the DVR/NVR's supported playback API and streams the result to the authorized client.
- No full-day footage is copied to Supabase. Evidence snapshots and alert metadata follow explicit retention settings; recordings remain on the recorder disk.
- If the recorder is unreachable, Sahla reports playback unavailable rather than silently falling back to cloud video storage.

## Notifications
Route alerts by branch, rule and severity to assigned roles (security, kitchen supervisor, branch manager). Support in-app push first, then WhatsApp Business templates only after the business connects and verifies its own WhatsApp Business account and recipients opt in. Never send credentials or unrestricted DVR links in messages.

## Operational acceptance checklist
- [ ] Gateway paired to the intended tenant and branch
- [ ] Camera VLAN and gateway connectivity tested
- [ ] ONVIF/RTSP or vendor DVR API compatibility confirmed for exact model/firmware
- [ ] Local credentials stored outside the web app and encrypted at rest
- [ ] TLS, gateway revocation, heartbeat and audit logging tested
- [ ] Live stream and DVR playback tested on desktop and mobile
- [ ] Detection thresholds validated on representative footage; false-positive rate measured
- [ ] Alert delivery, acknowledgement, escalation and retention tested
- [ ] Power/network-loss recovery and gateway auto-update tested

## Hardware-specific adapter
The exact DVR/NVR make, model and firmware are required before selecting a vendor adapter. Generic RTSP/ONVIF can provide live streams and basic discovery, but playback search/export, analytics metadata and channel control differ by manufacturer.
