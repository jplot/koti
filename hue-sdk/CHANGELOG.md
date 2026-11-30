# Changelog

All notable changes to this gem are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this gem adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- `Hue::Sdk.identify(host, port: 443)` names the bridge answering at an address from the identifier in its TLS
  certificate, without configuration or HTTP request.

### Changed

- **Breaking:** `Settings#remote_access` is now `portal_services`, named after the bridge's `portalservices`, which the
  app's onboarding writes from its extended analytics question.
- After a 429, the next request to the same bridge resource waits as the app's rate limiter does: up to 30 s,
  whatever its method. `RateLimitError#retry_after` gives the seconds a CLIP request's Retry-After named.
- **Breaking:** every bridge request is sent once, as the app sends it: a GET, PUT or DELETE whose connection
  drops before the answer, or whose answer outlasts `read_timeout`, raises `ConnectionError` instead of going out a
  second time. A keep-alive connection the bridge closed while idle is reopened before the request is written.
- **Breaking:** entertainment `stream` no longer reads the lights of the area before streaming nor puts them
  back after it: the bridge leaves them on the last frame.
- **Breaking:** `events` no longer reconnects, nor sends its request a second time as Net::HTTP would: it reads
  the stream once and raises `ConnectionError` when it breaks. `Events::Stream` takes the `last_event_id:` of
  an earlier stream to resume from; `sleeper:` is gone.
- When the stop fails, entertainment `stream` raises what ended the stream (the block's error, an interrupt or a
  timeout included, or a failed handshake) rather than the stop's error, which it raises only when nothing else
  did.

### Fixed

- The entertainment DTLS handshake sends a lost flight again after 1 s, then 2 s, and gives up after 5 s,
  as documented, instead of resending every 5 s and giving up after 20 s. A handshake losing three flights
  now fails at 5 s, where it succeeded at 15 s.
- An error reported in the event stream reaches the block as an event of kind `:error`, instead of ending the stream
  with `NoMethodError`. Its `resource_type` and `resource_id` are nil, and so is `Event#resource`.

### Added

- Configuration of the bridge address, identity, keys and timeouts through `Hue::Sdk.configure`.
- HTTPS connections pinned to the Signify root CA and to the configured bridge id, one
  keep-alive connection per thread and per fiber.
- CLIP v2 client mapping error statuses to `Hue::Sdk::Error` subclasses, partial success
  (207) included.
- Bridge discovery over mDNS, repeating the query so a lost packet does not hide the bridge.
- Pairing with the link button, returning the application key and the client key.
- A model and an entry point for each of the 47 resource types of the Bridge Pro firmware,
  offering only the operations the bridge accepts, with `owner`, `children` and `services`
  associations; deprecated fields are left out.
- Real-time events through `Hue::Sdk.events` and `Events::Stream`, which resumes from the id of the last
  message read (`Last-Event-ID`).
- Entertainment streaming over DTLS 1.2 with a pre-shared key (`require 'hue/sdk/entertainment'`,
  with the `ffi` gem), through the libssl Ruby's OpenSSL extension is linked with.
- RBS signatures for the whole public API.
- Typed values generated from the Hue app's own classes: `attributes` reads a resource as a
  `Hue::Sdk::Schema` value whose signature tells which fields the bridge always sends, and
  `update` and `create` accept the request classes the app sends (`Schema::LightUpdate`,
  `Schema::RoomAdd`…).
- Automations as typed values: `behavior_instance` reads its configuration with a class per script and its
  state with `BehaviorState`, and takes `BehaviorInstanceAdd` and `BehaviorInstanceUpdate`, triggers included.
  `Schema::BEHAVIOR_SCRIPTS` names the scripts.
- The configurations of accessories and MotionAware areas as typed values, under the scripts `hue_accessories`,
  `tap_switch`, `motion_sensor` (cameras) and `contact_sensor`. A configuration that would not go back whole stays a hash.
- `Event#attributes` gives the changes of an event as a typed value, without a request.
- `Hue::Sdk.settings` reads the time zone of the bridge over CLIP v2 and its other settings over CLIP v1. `update` writes
  its time zone, its clock, the blocking of plain HTTP, the portal services and the consent to share statistics over
  CLIP v1, and keeps the values written, reading only the blocking of plain HTTP back, as the app does.
- Hue Secure through the Hue account's cloud, loaded apart by `require 'hue/sdk/secure'` and never tested with a
  Hue Secure device: login through Auth0 with PKCE and the Hue app's client id, given by the caller; a token saved
  in mode 0600, kept current in the `token` setting, and renewed 30 s before it expires, once across threads; a
  client sending any request to the cloud with the token; the homes of the account over gRPC, with the `grpc` gem,
  each with its bridges and its devices by product type. `ResponseError` takes `source:`, so an error of the cloud
  reads `Hue cloud answered …`.
- Hue Secure arming, never tested with a device: `home.arm` reads and sets the arm state, updates the configuration,
  sounds the alarm and removes the arming or its geofence parts; `home.schedules` and `home.geofence` list, create,
  update and delete the arming schedules and the phones whose presence arms the home. Their answers and requests are
  classes of `Hue::Sdk::Secure::Schema`, generated from the app's into `schema/secure.json`.
- Hue Secure cameras, never tested with a device: `home.cameras` lists the cameras of a home, keeping one the gem
  cannot read, reads one, and sounds the speakers of the home together; a camera updates its settings and services,
  takes a snapshot, wakes up, reboots, resets, and sounds a chime or its siren. `Hue::Sdk::Secure.auto_responses`
  reads the responses a doorbell may play. Their classes come from the app's, which decode with `checked: true`.
- The Hue Secure timeline, never tested with a device: `home.events` reads one page at a time with its cursor, the
  first significant event and the insights of a phone, deletes, reports and purges events, deletes a clip, and
  sends the all-safe and alarm triggers. Each event reads with the class the app chooses by its type.
- `home.follow` follows a Hue Secure home over MQTT with the `mqtt` gem, as the app does, until the broker ends the
  connection, without publishing; each message reads as the app reads its topic.
- `home.media(passphrase)` opens the end-to-end encrypted media of a Hue Secure home with its passphrase, checked
  as the app checks it, and decrypts a camera's latest snapshot, an event's snapshot and an event's `snapshot_url`.
  The gem now depends on the `base64` gem.
- `media.clip` opens the key of a Hue Secure camera clip, and `ClipProxy`, a Rack application, serves the clip to a
  player with its media segments decrypted, as the app's local proxy does; `MessageEvent#camera_id` and `#clip_id`
  name the clip of a camera event. Never tested with a device. Playing clips needs the `ffi` and `m3u8` gems and
  GPAC's libgpac, which rewrites the segments.
- `media.download_clip` downloads a Hue Secure camera clip from Kinesis Video Streams, with the credentials the
  cloud hands out for it, and gives it as one MP4 file in clear, as the app saves it. Never tested with a device.
  It needs the `ffi`, `aws-sdk-kinesisvideo` and `aws-sdk-kinesisvideoarchivedmedia` gems and GPAC's libgpac. The
  settings gain `kinesis_region` (`eu-west-1`, the app's) and `kinesis_url`.
- `media.live_view` relays a Hue Secure camera's live view signaling between a browser's peer connection and the
  camera, over Kinesis Video's WebSocket, as the app does: it signs the offer with the home's keys and checks the
  camera's answer. Never tested with a device. It needs the `websocket-driver` and `aws-sigv4` gems.
- `Secure.subscription` reads the Hue Secure plans of the account and the devices each covers, as the app reads
  them. Never tested with a device. `Plan` computes what the app's screens decide by plan, for the client's own: a
  device's status, whether a motion area can be picked for arming, which camera settings the app checks and what it
  then does, and whether the alarm may pick a camera's people, pets and vehicles. The client gives what the cloud
  does not: whether a bridge of the home has a motion area, and the app's remote free-clips setting. The gem sends
  every change as it is given, as the app's screens shape what they offer rather than refuse a write.
- `camera.detections` gives the detection types a camera's activity zones allow, which the app's alarm devices screen
  offers for that camera. Never tested with a device.
- `home.start_trial(bridge_id, model_id:)` starts a bridge's free trial, as the app does for a bridge that has not
  started it. Never tested with a device.
