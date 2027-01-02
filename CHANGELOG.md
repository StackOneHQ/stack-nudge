# Changelog

All notable changes to stack-nudge are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Pre-1.0, breaking changes bump the **minor** version.

## [2.16.1](https://github.com/StackOneHQ/stack-nudge/compare/v2.16.0...v2.16.1) (2027-01-02)


### Bug Fixes

* **build:** ship the voice engine's licences and source ([#340](https://github.com/StackOneHQ/stack-nudge/issues/340)) ([169c8fc](https://github.com/StackOneHQ/stack-nudge/commit/169c8fc5272d72f2cfea8768f378df9a0e1c9bd2))
* **voice:** read translated phrases in their own language ([#339](https://github.com/StackOneHQ/stack-nudge/issues/339)) ([a988c33](https://github.com/StackOneHQ/stack-nudge/commit/a988c3376e2bf3ed24224739d461e1a79c0293f8))

## [2.16.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.15.0...v2.16.0) (2026-12-24)


### Features

* **extensions:** links between sessions, in the app ([#335](https://github.com/StackOneHQ/stack-nudge/issues/335)) ([2a0b714](https://github.com/StackOneHQ/stack-nudge/commit/2a0b7149454a9214d1cd92001c2c8928d0203706))
* **panel:** a setting to match the menu bar icon to the others ([#333](https://github.com/StackOneHQ/stack-nudge/issues/333)) ([458f573](https://github.com/StackOneHQ/stack-nudge/commit/458f573b2810f742a9dc76fdac7d1d9e6adea629))
* **sol-688:** show an extension's urgent badge in the menu bar ([#332](https://github.com/StackOneHQ/stack-nudge/issues/332)) ([4e501a0](https://github.com/StackOneHQ/stack-nudge/commit/4e501a0bb8a0896a81830137b59584f8584c2d2b))

## [2.15.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.14.1...v2.15.0) (2026-12-22)


### Features

* **extensions:** pass a note into a session, and a localnetwork capability ([#325](https://github.com/StackOneHQ/stack-nudge/issues/325)) ([d4d4338](https://github.com/StackOneHQ/stack-nudge/commit/d4d4338809e75251e768b07e6a578d36338fc6b7))


### Bug Fixes

* **mcp:** keep the bridge connected across an app restart ([#324](https://github.com/StackOneHQ/stack-nudge/issues/324)) ([3d43b58](https://github.com/StackOneHQ/stack-nudge/commit/3d43b5863a6ecf48c534ed3661bad78894e79aa0))

## [2.14.1](https://github.com/StackOneHQ/stack-nudge/compare/v2.14.0...v2.14.1) (2026-12-15)


### Bug Fixes

* **usage:** read Claude usage lines with a progress segment ([#322](https://github.com/StackOneHQ/stack-nudge/issues/322)) ([32e632e](https://github.com/StackOneHQ/stack-nudge/commit/32e632e84b66caf5d1e2e2eba1610cf25b2fd586))

## [2.14.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.13.3...v2.14.0) (2026-12-15)


### Features

* **extensions:** a catalogue can be a folder on this Mac ([#320](https://github.com/StackOneHQ/stack-nudge/issues/320)) ([58bd18a](https://github.com/StackOneHQ/stack-nudge/commit/58bd18ac9d6fccca9c7381d8c98f90beccfc39d9))

## [2.13.3](https://github.com/StackOneHQ/stack-nudge/compare/v2.13.2...v2.13.3) (2026-12-06)


### Bug Fixes

* **permissions:** one Automation row, reset only after a denial ([#316](https://github.com/StackOneHQ/stack-nudge/issues/316)) ([0e6a86a](https://github.com/StackOneHQ/stack-nudge/commit/0e6a86a25c1bbc0491fd1434188396404f770787))
* **usage:** back off further while Claude usage is rate limited ([#317](https://github.com/StackOneHQ/stack-nudge/issues/317)) ([938f9dc](https://github.com/StackOneHQ/stack-nudge/commit/938f9dc7820a8f97c5c20f6fad65b92698dc51f6))

## [2.13.2](https://github.com/StackOneHQ/stack-nudge/compare/v2.13.1...v2.13.2) (2026-12-05)


### Bug Fixes

* **usage:** skip a cached reading from before a login switch ([#314](https://github.com/StackOneHQ/stack-nudge/issues/314)) ([cd5eaf8](https://github.com/StackOneHQ/stack-nudge/commit/cd5eaf885a95fa1c1a890853dec07e860d356338))

## [2.13.1](https://github.com/StackOneHQ/stack-nudge/compare/v2.13.0...v2.13.1) (2026-12-03)


### Bug Fixes

* **events:** A marks finished agent turns read too ([#312](https://github.com/StackOneHQ/stack-nudge/issues/312)) ([95d7881](https://github.com/StackOneHQ/stack-nudge/commit/95d7881f4d1eb17ed88bc6f051e71ad03a05eeaf))

## [2.13.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.12.1...v2.13.0) (2026-12-03)


### Features

* **companion:** an unread alert event shows the alert pose ([#303](https://github.com/StackOneHQ/stack-nudge/issues/303)) ([e88ff2b](https://github.com/StackOneHQ/stack-nudge/commit/e88ff2b555d1f519387e5c73150fa80d225952a3))
* **companion:** Stacky wears a Santa costume through December ([#308](https://github.com/StackOneHQ/stack-nudge/issues/308)) ([70ac8af](https://github.com/StackOneHQ/stack-nudge/commit/70ac8af79063e2f806e701d2a2948c0c8f15308c))
* **extensions:** extensions add entries to the Debug menu ([#304](https://github.com/StackOneHQ/stack-nudge/issues/304)) ([aed456f](https://github.com/StackOneHQ/stack-nudge/commit/aed456f883ac892676d523d4d6018b398e79452c))
* **focus:** open an event's own Herdr pane ([#307](https://github.com/StackOneHQ/stack-nudge/issues/307)) ([e28adb4](https://github.com/StackOneHQ/stack-nudge/commit/e28adb414ea96e75f852a250cae0532740b96cc6))
* **github:** a setting to leave team review requests out of the PRs tab ([#305](https://github.com/StackOneHQ/stack-nudge/issues/305)) ([8b4681e](https://github.com/StackOneHQ/stack-nudge/commit/8b4681eb5f97f908a8876f02f22a252871117818))


### Bug Fixes

* **companion:** the badge counts what the Events tab counts ([#301](https://github.com/StackOneHQ/stack-nudge/issues/301)) ([37b92a6](https://github.com/StackOneHQ/stack-nudge/commit/37b92a642be038599fa2e748d3472f74e6692cda))
* **events:** a PR comment row opens the PR, not the diff ([#299](https://github.com/StackOneHQ/stack-nudge/issues/299)) ([9ec796c](https://github.com/StackOneHQ/stack-nudge/commit/9ec796c7c244526f07b48ba3a88d69e270e836d7))
* **install:** copy the app with cp -R ([#311](https://github.com/StackOneHQ/stack-nudge/issues/311)) ([a8901f9](https://github.com/StackOneHQ/stack-nudge/commit/a8901f94d6d945fea047a6a4b502203db31a983c))
* **prs:** one Esc hint in the footer ([#302](https://github.com/StackOneHQ/stack-nudge/issues/302)) ([973da29](https://github.com/StackOneHQ/stack-nudge/commit/973da29eb58080a89e3cbf529d1705d35629ad00))
* **speech:** settle the line offered, key the wedge clock to it, time out a stuck say ([#298](https://github.com/StackOneHQ/stack-nudge/issues/298)) ([2157440](https://github.com/StackOneHQ/stack-nudge/commit/2157440d03995c789c79104b9a1ec4800f2383e1))
* **tests:** keep the test suite out of the user's Keychain ([#309](https://github.com/StackOneHQ/stack-nudge/issues/309)) ([6e7e09e](https://github.com/StackOneHQ/stack-nudge/commit/6e7e09e7a35bacb0e8230b2ccfa202f2d0a88412))

## [2.12.1](https://github.com/StackOneHQ/stack-nudge/compare/v2.12.0...v2.12.1) (2026-12-01)


### Bug Fixes

* **speech:** queue lines in the app instead of cancelling on a full daemon ([#296](https://github.com/StackOneHQ/stack-nudge/issues/296)) ([0845b84](https://github.com/StackOneHQ/stack-nudge/commit/0845b848e69a7b88cbc249fd3593db6b8a3deb29))


### Performance Improvements

* **outcomes:** read refs once per repository, scope the per-Stop refresh ([#295](https://github.com/StackOneHQ/stack-nudge/issues/295)) ([ccfea01](https://github.com/StackOneHQ/stack-nudge/commit/ccfea017dd6a116e33c0dc3d1f5b8e23eadb0233))

## [2.12.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.11.0...v2.12.0) (2026-11-30)


### Features

* **events:** spot a turn that ends on a question, and filter on it ([#293](https://github.com/StackOneHQ/stack-nudge/issues/293)) ([4062e68](https://github.com/StackOneHQ/stack-nudge/commit/4062e68954197c0a015d07272746960e35463b59))

## [2.11.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.10.0...v2.11.0) (2026-11-25)


### Features

* **extensions:** deliver event:session to trusted services ([#284](https://github.com/StackOneHQ/stack-nudge/issues/284)) ([0e464b8](https://github.com/StackOneHQ/stack-nudge/commit/0e464b8a10f69c90ded45d509724fecf2f46cec7))
* **extensions:** send key presses on a service's tab to it ([#282](https://github.com/StackOneHQ/stack-nudge/issues/282)) ([cb208a1](https://github.com/StackOneHQ/stack-nudge/commit/cb208a1922f8dec78c61f740465552dd2128d17d))
* **extensions:** show service feed events, with an action and retract ([#283](https://github.com/StackOneHQ/stack-nudge/issues/283)) ([428bb74](https://github.com/StackOneHQ/stack-nudge/commit/428bb744eaca2cd3be72411ca6d6248ef92bd356))
* **mcp:** a local MCP server for reading settings and sessions ([#286](https://github.com/StackOneHQ/stack-nudge/issues/286)) ([f6afd67](https://github.com/StackOneHQ/stack-nudge/commit/f6afd67af8a3d5db3141204542cc4336b6edc028))
* **mcp:** extensions offer tools and events through the MCP server ([#289](https://github.com/StackOneHQ/stack-nudge/issues/289)) ([f3c76d3](https://github.com/StackOneHQ/stack-nudge/commit/f3c76d34527dba3f17a817bd59d01811c78b2d43))
* **mcp:** settings_set, notify and mute, with a write switch and audit lines ([#287](https://github.com/StackOneHQ/stack-nudge/issues/287)) ([7218b7d](https://github.com/StackOneHQ/stack-nudge/commit/7218b7d0840186f6316ae8b7c08099e17b009662))
* **mcp:** stack-nudge's events over MCP Events, push and poll ([#288](https://github.com/StackOneHQ/stack-nudge/issues/288)) ([fffed69](https://github.com/StackOneHQ/stack-nudge/commit/fffed694bf496b7d4800aca2c17d1373f37d2879))
* **settings:** an MCP category, with setup for each client, and the version in the footer ([#291](https://github.com/StackOneHQ/stack-nudge/issues/291)) ([0e15dac](https://github.com/StackOneHQ/stack-nudge/commit/0e15dac45ee36fb0e0beabe1b30c1ea0fe9afc05))
* **update:** a nightly channel, built from main at 02:00 UTC, which Settings can switch to ([61c8614](https://github.com/StackOneHQ/stack-nudge/commit/61c861410bfc769cd2e987f5d52093ede5455ccf))


### Bug Fixes

* **ci:** don't fail the nightly publish when there's no older build to drop ([#281](https://github.com/StackOneHQ/stack-nudge/issues/281)) ([6fe883f](https://github.com/StackOneHQ/stack-nudge/commit/6fe883fbe8539ba53fc75e7a0c0a345e5426a41b))
* **extensions:** hold a restarted service's keys until it sends a document ([#285](https://github.com/StackOneHQ/stack-nudge/issues/285)) ([87b5a28](https://github.com/StackOneHQ/stack-nudge/commit/87b5a2838457e4cd5fd169752893caa25c9fec23))
* **extensions:** offer updates to installs that predate source records ([#279](https://github.com/StackOneHQ/stack-nudge/issues/279)) ([0984a75](https://github.com/StackOneHQ/stack-nudge/commit/0984a7544c3aebb5f7ec86f7c422a4d3c43b227d))
* **mcp:** speak a client's nudge, and name Claude Desktop ([#290](https://github.com/StackOneHQ/stack-nudge/issues/290)) ([fb7d426](https://github.com/StackOneHQ/stack-nudge/commit/fb7d42693f6c29a82b8c40624086c5ca91093519))

## [2.10.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.9.0...v2.10.0) (2026-11-24)


### Features

* **events:** tag chips, read state, Clear all and grouped feedback ([#273](https://github.com/StackOneHQ/stack-nudge/issues/273)) ([7d13847](https://github.com/StackOneHQ/stack-nudge/commit/7d138479625eb05f88d94600abdcc09bf6d5cb20))
* **github:** GitHub activity in the feed and a PRs tab ([#270](https://github.com/StackOneHQ/stack-nudge/issues/270)) ([7951835](https://github.com/StackOneHQ/stack-nudge/commit/7951835c5d95cf4c91d422882a03cf039747b924))
* **sessions:** resume a recent Claude Code session or start one in a repo ([#234](https://github.com/StackOneHQ/stack-nudge/issues/234)) ([73107f4](https://github.com/StackOneHQ/stack-nudge/commit/73107f482310242e8e44ecd1aabd6a5483ba6567))
* **settings:** give each integration its own page ([#269](https://github.com/StackOneHQ/stack-nudge/issues/269)) ([a51eb1d](https://github.com/StackOneHQ/stack-nudge/commit/a51eb1df75a25cf28a8453aa7a9d29791d719d7e))


### Bug Fixes

* **panel:** follow-ups to the events, GitHub and session launcher changes ([#276](https://github.com/StackOneHQ/stack-nudge/issues/276)) ([b67ac3c](https://github.com/StackOneHQ/stack-nudge/commit/b67ac3c5608cf535ae7c1d26d5eb8bb252a2eb6d))
* **update:** keep downloads in a folder of their own so Preparing doesn't stall ([#267](https://github.com/StackOneHQ/stack-nudge/issues/267)) ([b25b31b](https://github.com/StackOneHQ/stack-nudge/commit/b25b31b47f6c9711c9363ffb2e7ec54461580a0e))
* **widget:** the update screen stays up in the widget and returns to the pill ([#244](https://github.com/StackOneHQ/stack-nudge/issues/244)) ([fc980a6](https://github.com/StackOneHQ/stack-nudge/commit/fc980a6d1bbeb546881a501bff043b0a0d8e550f))

## [2.9.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.8.0...v2.9.0) (2026-11-22)


### Features

* **extensions:** check catalogues hourly and flag updates in Settings ([#265](https://github.com/StackOneHQ/stack-nudge/issues/265)) ([ae4b823](https://github.com/StackOneHQ/stack-nudge/commit/ae4b8233a8cb19ed34270483fde62fff1c39ca2a))

## [2.8.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.7.0...v2.8.0) (2026-11-20)


### Features

* **usage:** give every Claude login its own usage row ([#262](https://github.com/StackOneHQ/stack-nudge/issues/262)) ([a7618ec](https://github.com/StackOneHQ/stack-nudge/commit/a7618ec3c2a5b8a95417f1eb5e7b04f21bb8370d))
* **usage:** give every Codex login its own row and show its email ([#263](https://github.com/StackOneHQ/stack-nudge/issues/263)) ([79587ff](https://github.com/StackOneHQ/stack-nudge/commit/79587ffa1190374cfff37c5eaa72be8c88d209b4))
* **usage:** refresh every Claude login on the machine ([#261](https://github.com/StackOneHQ/stack-nudge/issues/261)) ([be01f75](https://github.com/StackOneHQ/stack-nudge/commit/be01f757441ddf05dbcefb5c29cd19baad737a85))

## [2.7.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.6.0...v2.7.0) (2026-11-19)


### Features

* **extensions:** add other catalogues to settings ([#256](https://github.com/StackOneHQ/stack-nudge/issues/256)) ([e270a6a](https://github.com/StackOneHQ/stack-nudge/commit/e270a6a04e94f06f8cfd4a57de9430eb1ba4070e))
* **extensions:** read the app's catalogue from the extensions marketplace ([#258](https://github.com/StackOneHQ/stack-nudge/issues/258)) ([6cf6ebc](https://github.com/StackOneHQ/stack-nudge/commit/6cf6ebccc688b55bb5de235dff7b79d0ec1337fe))
* **update:** always show the update output ([#260](https://github.com/StackOneHQ/stack-nudge/issues/260)) ([a494f7b](https://github.com/StackOneHQ/stack-nudge/commit/a494f7bda22bef476e031282adc1dca0ef327b80))

## [2.6.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.5.0...v2.6.0) (2026-11-19)


### Features

* **extensions:** read catalogues from other GitHub repos ([#251](https://github.com/StackOneHQ/stack-nudge/issues/251)) ([ec7b8e7](https://github.com/StackOneHQ/stack-nudge/commit/ec7b8e717ea4c14f90c7dd70313bd2fb75e7e39e))


### Bug Fixes

* **extensions:** check requires on the path extensions run with ([#248](https://github.com/StackOneHQ/stack-nudge/issues/248)) ([ac20c65](https://github.com/StackOneHQ/stack-nudge/commit/ac20c6527ca40a2ee07b86ccea7e5384f0b1f3e9))
* **extensions:** stop services left running by a crash on next launch ([#249](https://github.com/StackOneHQ/stack-nudge/issues/249)) ([f19f522](https://github.com/StackOneHQ/stack-nudge/commit/f19f522caf8ecd612080bfd36212713c6b42bd30))
* **extensions:** trust named catalogues only, check tiers per source ([#255](https://github.com/StackOneHQ/stack-nudge/issues/255)) ([03b559a](https://github.com/StackOneHQ/stack-nudge/commit/03b559ada6526f483472a74f55d6554a03a3972a))

## [2.5.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.4.1...v2.5.0) (2026-11-18)


### Features

* **companion:** a floating Stacky that reacts to your agents ([#233](https://github.com/StackOneHQ/stack-nudge/issues/233)) ([205b9f2](https://github.com/StackOneHQ/stack-nudge/commit/205b9f2f4ed5b58a74a67d6677d3c3408e74d605))
* **events:** feed events from scripts beside agent events ([#235](https://github.com/StackOneHQ/stack-nudge/issues/235)) ([de171e6](https://github.com/StackOneHQ/stack-nudge/commit/de171e6c86f919ed4e17919734c6dad443b9c327))
* **extensions:** Away, lock the Mac when your phone leaves ([#245](https://github.com/StackOneHQ/stack-nudge/issues/245)) ([d823363](https://github.com/StackOneHQ/stack-nudge/commit/d823363f8d65f11a26d355eb77970f63fb559185))
* **extensions:** service extensions design and host service mode ([#243](https://github.com/StackOneHQ/stack-nudge/issues/243)) ([3ffb47a](https://github.com/StackOneHQ/stack-nudge/commit/3ffb47a8c583a1627de88a55f7c94639a447013e))
* **sol-744:** pylon: hide no-account email spam, x twice marks spam ([#252](https://github.com/StackOneHQ/stack-nudge/issues/252)) ([3a39c46](https://github.com/StackOneHQ/stack-nudge/commit/3a39c46e42462f32369c1672d7524f29a2cdeaed))


### Bug Fixes

* **extensions:** cap and clean what an extension puts in app.log ([#250](https://github.com/StackOneHQ/stack-nudge/issues/250)) ([85d3b10](https://github.com/StackOneHQ/stack-nudge/commit/85d3b101688efdd0ddf7744eb36cbb7e1897d728))
* **extensions:** don't lock when Away's phone moves to a new identifier ([#253](https://github.com/StackOneHQ/stack-nudge/issues/253)) ([9ebb056](https://github.com/StackOneHQ/stack-nudge/commit/9ebb056f528fffda6f465c259752530cd2981035))
* **github:** a sign-in whose token didn't save no longer reads as signed in ([#230](https://github.com/StackOneHQ/stack-nudge/issues/230)) ([f92b742](https://github.com/StackOneHQ/stack-nudge/commit/f92b7420a15aaa97c0a912916011e6dfb0a50338))
* **notify:** leave headless agent runs alone ([#229](https://github.com/StackOneHQ/stack-nudge/issues/229)) ([f38f398](https://github.com/StackOneHQ/stack-nudge/commit/f38f3982e53cb324d91c7b0d37697a6a7fe8b6d6))
* **widget:** show the weekly window when Claude reports no 5-hour one ([#236](https://github.com/StackOneHQ/stack-nudge/issues/236)) ([d630272](https://github.com/StackOneHQ/stack-nudge/commit/d6302724dd0d8f853426c0acfb3e5fbe3b672295))

## [2.4.1](https://github.com/StackOneHQ/stack-nudge/compare/v2.4.0...v2.4.1) (2026-11-03)


### Bug Fixes

* **sol-622:** pylon: pass banner text to osascript as arguments only ([#237](https://github.com/StackOneHQ/stack-nudge/issues/237)) ([e53faeb](https://github.com/StackOneHQ/stack-nudge/commit/e53faeb2c48e5d2115b96bd3b6c19fe6de12995b))

## [2.4.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.3.0...v2.4.0) (2026-11-03)


### Features

* **extensions:** show urgent badges on the widget and colour-code Pylon rows ([#232](https://github.com/StackOneHQ/stack-nudge/issues/232)) ([3f9f8eb](https://github.com/StackOneHQ/stack-nudge/commit/3f9f8ebcbb865645194f0751e6dc8d6c28780fa1))

## [2.3.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.2.1...v2.3.0) (2026-10-30)


### Features

* **extensions:** add a Pylon tab for customer responses waiting on us ([#225](https://github.com/StackOneHQ/stack-nudge/issues/225)) ([a982d22](https://github.com/StackOneHQ/stack-nudge/commit/a982d22469926280560ea0a25025d2ad5f30ac89))
* **panel:** Settings… in the menu bar menu and ⌘, to open Settings ([#227](https://github.com/StackOneHQ/stack-nudge/issues/227)) ([d1d88c8](https://github.com/StackOneHQ/stack-nudge/commit/d1d88c8f178759c991d91dba9b66357699d2fe35))


### Bug Fixes

* **panel:** swallow a held key after recording a shortcut ([#226](https://github.com/StackOneHQ/stack-nudge/issues/226)) ([19b18d4](https://github.com/StackOneHQ/stack-nudge/commit/19b18d495e9a513e72adce5d97ffa653f3c18f16))
* **widget:** turning the widget on no longer squeezes the panel into a pill ([#228](https://github.com/StackOneHQ/stack-nudge/issues/228)) ([cf6d472](https://github.com/StackOneHQ/stack-nudge/commit/cf6d472719babe2a5587143049f4b964af572eb3))

## [2.2.1](https://github.com/StackOneHQ/stack-nudge/compare/v2.2.0...v2.2.1) (2026-10-29)


### Bug Fixes

* **panel:** follow a Claude login switch in the usage tab ([#222](https://github.com/StackOneHQ/stack-nudge/issues/222)) ([98b4a4b](https://github.com/StackOneHQ/stack-nudge/commit/98b4a4be0d7ba59ed5d2ca3cf90042a57540b066))
* **panel:** make the keys mean the same thing on every page ([#224](https://github.com/StackOneHQ/stack-nudge/issues/224)) ([535d862](https://github.com/StackOneHQ/stack-nudge/commit/535d8625c46687613c67d8b6df1e05a6e4e55040))

## [2.2.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.1.6...v2.2.0) (2026-10-23)


### Features

* **bootstrap:** reconcile agent hooks with a per-version manifest ([#219](https://github.com/StackOneHQ/stack-nudge/issues/219)) ([4342107](https://github.com/StackOneHQ/stack-nudge/commit/43421075cfe1f7c48879680b9e44ea2fa98e8a54))


### Bug Fixes

* **panel:** jump to an iTerm2 tab without a 5s wait ([#208](https://github.com/StackOneHQ/stack-nudge/issues/208)) ([4f921a3](https://github.com/StackOneHQ/stack-nudge/commit/4f921a37537dbf22d2d98bc18d61e41aa2d2ab14))
* **panel:** release the hook when jumping to a prompt ([#217](https://github.com/StackOneHQ/stack-nudge/issues/217)) ([b6179fb](https://github.com/StackOneHQ/stack-nudge/commit/b6179fb937cb7ef8307715963cbac6c5b7f28518))

## [2.1.6](https://github.com/StackOneHQ/stack-nudge/compare/v2.1.5...v2.1.6) (2026-10-16)


### Bug Fixes

* **panel:** count each Claude request once in the usage graph ([#218](https://github.com/StackOneHQ/stack-nudge/issues/218)) ([b186307](https://github.com/StackOneHQ/stack-nudge/commit/b186307315aa9f2c4993f7aa8e8f4fa5a967b761))
* **update:** don't let a wedged launchctl strand the restart ([#214](https://github.com/StackOneHQ/stack-nudge/issues/214)) ([1094c48](https://github.com/StackOneHQ/stack-nudge/commit/1094c4879b1c44ae7e88f074181205fd2574731b))
* **update:** point the launch agents at the bundle the update installed ([#216](https://github.com/StackOneHQ/stack-nudge/issues/216)) ([802bb59](https://github.com/StackOneHQ/stack-nudge/commit/802bb590b5d96c4dc51ab08674f4905eb3845d30))

## [2.1.5](https://github.com/StackOneHQ/stack-nudge/compare/v2.1.4...v2.1.5) (2026-10-14)


### Bug Fixes

* **hooks:** don't block a permission event we couldn't classify ([#212](https://github.com/StackOneHQ/stack-nudge/issues/212)) ([bbf8505](https://github.com/StackOneHQ/stack-nudge/commit/bbf85057e3796cf366888d63ffb174a54561620f))

## [2.1.4](https://github.com/StackOneHQ/stack-nudge/compare/v2.1.3...v2.1.4) (2026-10-12)


### Bug Fixes

* **panel:** read only the tail of a transcript ([#210](https://github.com/StackOneHQ/stack-nudge/issues/210)) ([afbe2bc](https://github.com/StackOneHQ/stack-nudge/commit/afbe2bce0887bacf0439bb73b8e223403871a511))

## [2.1.3](https://github.com/StackOneHQ/stack-nudge/compare/v2.1.2...v2.1.3) (2026-10-08)


### Bug Fixes

* **extensions:** bump derby, and refuse a change that forgets to ([#209](https://github.com/StackOneHQ/stack-nudge/issues/209)) ([9fa83c0](https://github.com/StackOneHQ/stack-nudge/commit/9fa83c0f172e215c4a47bf433554df94194156a1))
* **panel:** refresh an extension tab when the panel comes back ([#197](https://github.com/StackOneHQ/stack-nudge/issues/197)) ([ccd2f6f](https://github.com/StackOneHQ/stack-nudge/commit/ccd2f6fc735cb04a775bf5266d57218dbc444065))

## [2.1.2](https://github.com/StackOneHQ/stack-nudge/compare/v2.1.1...v2.1.2) (2026-09-25)


### Bug Fixes

* **panel:** scroll the outcomes overview with the arrow keys ([#203](https://github.com/StackOneHQ/stack-nudge/issues/203)) ([49d05b8](https://github.com/StackOneHQ/stack-nudge/commit/49d05b82d871637ae64c960a799edd4c92acb68a))

## [2.1.1](https://github.com/StackOneHQ/stack-nudge/compare/v2.1.0...v2.1.1) (2026-09-24)


### Bug Fixes

* **panel:** find the right iTerm2 tab for tmux panes on any title setup ([#201](https://github.com/StackOneHQ/stack-nudge/issues/201)) ([dc74f32](https://github.com/StackOneHQ/stack-nudge/commit/dc74f32dca76cca7882517c5b3c064c35c42b634))

## [2.1.0](https://github.com/StackOneHQ/stack-nudge/compare/v2.0.1...v2.1.0) (2026-09-23)


### Features

* **usage:** track a fair-usage budget for pi on the Usage tab ([#199](https://github.com/StackOneHQ/stack-nudge/issues/199)) ([ed28f26](https://github.com/StackOneHQ/stack-nudge/commit/ed28f2690f1762008c93f84443d573171563fff7))

## [2.0.1](https://github.com/StackOneHQ/stack-nudge/compare/v2.0.0...v2.0.1) (2026-09-18)


### Bug Fixes

* **panel:** extensions keyboard nav, tab strip and scroll bars ([#194](https://github.com/StackOneHQ/stack-nudge/issues/194)) ([f779ad1](https://github.com/StackOneHQ/stack-nudge/commit/f779ad158416ddfa5fd9381843c560193583a583))
* **panel:** walk every control on the extensions browser ([#196](https://github.com/StackOneHQ/stack-nudge/issues/196)) ([ffed721](https://github.com/StackOneHQ/stack-nudge/commit/ffed721276457ca228836a14ad09b2a614343318))

## [2.0.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.35.0...v2.0.0) (2026-09-18)


### ⚠ BREAKING CHANGES

* **extensions:** the Token Derby, and a settings form for extension config ([#190](https://github.com/StackOneHQ/stack-nudge/issues/190))

### Features

* **extensions:** the Token Derby, and a settings form for extension config ([#190](https://github.com/StackOneHQ/stack-nudge/issues/190)) ([cb20f30](https://github.com/StackOneHQ/stack-nudge/commit/cb20f303b0acec813c5c982c706409653d6b691c))

## [1.35.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.34.1...v1.35.0) (2026-09-18)


### Features

* **notify:** tag subagent permission prompts and skip their premature stop ([#187](https://github.com/StackOneHQ/stack-nudge/issues/187)) ([f4cebda](https://github.com/StackOneHQ/stack-nudge/commit/f4cebdae4905601a50bb4b9a153432444cfc3b40))
* **panel:** account-wide codex usage, and a claude cache fast path ([#186](https://github.com/StackOneHQ/stack-nudge/issues/186)) ([676b05d](https://github.com/StackOneHQ/stack-nudge/commit/676b05d957e7d4b18cdcc8d1f1dfd39b2b1d4a53))
* **panel:** add Settings About, and fit the page to the panel minimum ([#191](https://github.com/StackOneHQ/stack-nudge/issues/191)) ([7654e62](https://github.com/StackOneHQ/stack-nudge/commit/7654e62a56ab17e314df7ed2f61d167d2f03702d))
* **panel:** download, install and remove extensions ([#188](https://github.com/StackOneHQ/stack-nudge/issues/188)) ([a85b85f](https://github.com/StackOneHQ/stack-nudge/commit/a85b85f007f4881704fee8931d7f28e53e440786))
* **panel:** run and render out-of-process extensions ([#183](https://github.com/StackOneHQ/stack-nudge/issues/183)) ([e65cfa4](https://github.com/StackOneHQ/stack-nudge/commit/e65cfa4219ef2ed3d28a130c0326c530e2f2a945))


### Bug Fixes

* **panel:** keep settings rows anchored to the top ([#189](https://github.com/StackOneHQ/stack-nudge/issues/189)) ([432d977](https://github.com/StackOneHQ/stack-nudge/commit/432d9772ede238a410b3cf4e112907b5d4ee7770))

## [1.34.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.34.0...v1.34.1) (2026-09-17)


### Bug Fixes

* **panel:** group Settings into categories instead of one 51-row list ([#181](https://github.com/StackOneHQ/stack-nudge/issues/181)) ([5b99f59](https://github.com/StackOneHQ/stack-nudge/commit/5b99f59b8c081bf0dc5e4e7759a9e7ab914fac2b))
* **panel:** stop the claude usage probe timing out ([#182](https://github.com/StackOneHQ/stack-nudge/issues/182)) ([ec273cc](https://github.com/StackOneHQ/stack-nudge/commit/ec273cc5c0b973b85eed7c40df76b83ae732b8c0))
* **panel:** tab key routing, runtime tabs, and per-client usage freshness ([#180](https://github.com/StackOneHQ/stack-nudge/issues/180)) ([6946b03](https://github.com/StackOneHQ/stack-nudge/commit/6946b03a48c07b8a6428d148d3d887ad19387ed5))

## [1.34.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.33.1...v1.34.0) (2026-09-15)


### Features

* **panel:** per-client usage errors and reset clock times ([#175](https://github.com/StackOneHQ/stack-nudge/issues/175)) ([0faf006](https://github.com/StackOneHQ/stack-nudge/commit/0faf00605ef9b3a1436715947ffea9ab1abcdd87))
* **panel:** show a pace marker on Usage tab quota bars ([#176](https://github.com/StackOneHQ/stack-nudge/issues/176)) ([97d9ac4](https://github.com/StackOneHQ/stack-nudge/commit/97d9ac425343ceeead35d5008a191b6378561a71))


### Bug Fixes

* **notify:** stop nudging about plans already approved in the terminal ([#177](https://github.com/StackOneHQ/stack-nudge/issues/177)) ([427f764](https://github.com/StackOneHQ/stack-nudge/commit/427f7640cba3b9bdd1c8d3ba90e8c627c6a3a1e2))

## [1.33.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.33.0...v1.33.1) (2026-09-14)


### Bug Fixes

* **notify:** stop nudging about answered prompts, and rate-limit finished-turn DMs ([#173](https://github.com/StackOneHQ/stack-nudge/issues/173)) ([677ab14](https://github.com/StackOneHQ/stack-nudge/commit/677ab145dd1b727dbe822b39e6d39f4fbb2494bf))

## [1.33.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.32.0...v1.33.0) (2026-09-09)


### Features

* **panel:** read tmux pane titles, and an opt-in to name sessions from them ([#169](https://github.com/StackOneHQ/stack-nudge/issues/169)) ([4f1399f](https://github.com/StackOneHQ/stack-nudge/commit/4f1399ff898d71beb56a10cf14658179e4c0a879))


### Bug Fixes

* **voice:** recover from a wedged stackvox daemon ([#170](https://github.com/StackOneHQ/stack-nudge/issues/170)) ([223f981](https://github.com/StackOneHQ/stack-nudge/commit/223f98163773ae2e381a35df4df1c6da36d1f494))

## [1.32.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.31.0...v1.32.0) (2026-09-07)


### Features

* **agents:** add pi coding-agent support ([#165](https://github.com/StackOneHQ/stack-nudge/issues/165)) ([acc6364](https://github.com/StackOneHQ/stack-nudge/commit/acc63641d4f7abb945d939a03433fe0fb2aec1ba))
* **panel:** navigable history rows, and an events footer that fits the panel ([#167](https://github.com/StackOneHQ/stack-nudge/issues/167)) ([fecfb9b](https://github.com/StackOneHQ/stack-nudge/commit/fecfb9b288c2c699f3364bde85fc29ad685fbca8))

## [1.31.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.30.0...v1.31.0) (2026-09-04)


### Features

* multi-client widget usage, prompt reminders, event history, and Slack delivery ([#164](https://github.com/StackOneHQ/stack-nudge/issues/164)) ([1b381eb](https://github.com/StackOneHQ/stack-nudge/commit/1b381ebdf1121f1c2b441f78878840c2eeb8c362))

## [1.30.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.29.0...v1.30.0) (2026-08-21)


### Features

* **sessions:** link tabs and focus panes under tmux ([#160](https://github.com/StackOneHQ/stack-nudge/issues/160)) ([5e08989](https://github.com/StackOneHQ/stack-nudge/commit/5e089894fee3d6553c14b58eddac718ad394546a))

## [1.29.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.28.2...v1.29.0) (2026-08-21)


### Features

* **widget:** free placement for the compact widget ([#159](https://github.com/StackOneHQ/stack-nudge/issues/159)) ([ee68ceb](https://github.com/StackOneHQ/stack-nudge/commit/ee68ceb433b1b39b00d1e16dc187bdd60813ae84))

## [1.28.2](https://github.com/StackOneHQ/stack-nudge/compare/v1.28.1...v1.28.2) (2026-08-18)


### Bug Fixes

* **panel:** scope session mute per session, not per project ([#157](https://github.com/StackOneHQ/stack-nudge/issues/157)) ([72a0117](https://github.com/StackOneHQ/stack-nudge/commit/72a011767b633d74eaf7f80802b69a0d3b41edd7))

## [1.28.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.28.0...v1.28.1) (2026-08-14)


### Bug Fixes

* **panel:** quota poll cadence, stale reset times, and unlabelled permission banners ([#155](https://github.com/StackOneHQ/stack-nudge/issues/155)) ([29e2ef5](https://github.com/StackOneHQ/stack-nudge/commit/29e2ef5ca4808721e9450f961c92d65e3125a746))

## [1.28.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.27.0...v1.28.0) (2026-08-11)


### Features

* **panel:** capture codex sessions in the outcomes tab ([#153](https://github.com/StackOneHQ/stack-nudge/issues/153)) ([5591894](https://github.com/StackOneHQ/stack-nudge/commit/5591894c2d143452ad86e1d58ebbec94f33d5ac2))


### Bug Fixes

* **panel:** stop the tickets list flickering at ticket boundaries ([#152](https://github.com/StackOneHQ/stack-nudge/issues/152)) ([adf32cb](https://github.com/StackOneHQ/stack-nudge/commit/adf32cb643ccb3b4ad749b29f5b9a94bff56b66f))

## [1.27.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.26.3...v1.27.0) (2026-08-10)


### Features

* **panel:** add insights overview to the outcomes tab ([#150](https://github.com/StackOneHQ/stack-nudge/issues/150)) ([19111b2](https://github.com/StackOneHQ/stack-nudge/commit/19111b2ce1e10b7ffd2022c38c9a198eb9c3f1eb))

## [1.26.3](https://github.com/StackOneHQ/stack-nudge/compare/v1.26.2...v1.26.3) (2026-08-08)


### Bug Fixes

* **panel:** hand focus to the source app on every open-editor path ([#148](https://github.com/StackOneHQ/stack-nudge/issues/148)) ([09ea677](https://github.com/StackOneHQ/stack-nudge/commit/09ea6775ef104abc1130956a13fd5bd94ac259ce))

## [1.26.2](https://github.com/StackOneHQ/stack-nudge/compare/v1.26.1...v1.26.2) (2026-08-05)


### Bug Fixes

* **panel:** prune agent infrastructure from the sessions pane and carry renames into notifications ([#146](https://github.com/StackOneHQ/stack-nudge/issues/146)) ([590f561](https://github.com/StackOneHQ/stack-nudge/commit/590f561895f251cb2fd2d41b2ba050dbc45741a0))

## [1.26.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.26.0...v1.26.1) (2026-07-29)


### Bug Fixes

* **panel:** count the Tickets badge as rendered groups, and cut the tab's refresh cost ([#143](https://github.com/StackOneHQ/stack-nudge/issues/143)) ([ce2d0b7](https://github.com/StackOneHQ/stack-nudge/commit/ce2d0b78a5630c7ab60111dfe7d856064397da5b))
* **panel:** refresh a stale hook script so handoffs record ([#144](https://github.com/StackOneHQ/stack-nudge/issues/144)) ([20ad229](https://github.com/StackOneHQ/stack-nudge/commit/20ad22908b50752457b6a293ad5f93fda6f8de9b))

## [1.26.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.25.3...v1.26.0) (2026-07-27)


### Features

* **panel:** usage history graph pane ([#139](https://github.com/StackOneHQ/stack-nudge/issues/139)) ([34e2eda](https://github.com/StackOneHQ/stack-nudge/commit/34e2eda80e21b58591b83e517b91b4b5e1f3f2d2))


### Bug Fixes

* **voice:** speak the welcome shortcut as words ([#141](https://github.com/StackOneHQ/stack-nudge/issues/141)) ([d0904ba](https://github.com/StackOneHQ/stack-nudge/commit/d0904ba5083f83f7574c98ebb584a00c5750b481))

## [1.25.3](https://github.com/StackOneHQ/stack-nudge/compare/v1.25.2...v1.25.3) (2026-07-27)


### Bug Fixes

* **panel:** keyboard-navigate the unwired-agents banner ([#137](https://github.com/StackOneHQ/stack-nudge/issues/137)) ([caf7f5b](https://github.com/StackOneHQ/stack-nudge/commit/caf7f5bad60f12198245d55e74ced4cc9fb22835))

## [1.25.2](https://github.com/StackOneHQ/stack-nudge/compare/v1.25.1...v1.25.2) (2026-07-20)


### Bug Fixes

* **panel:** stop the top bar shifting when a Stop row is selected ([#135](https://github.com/StackOneHQ/stack-nudge/issues/135)) ([df46f64](https://github.com/StackOneHQ/stack-nudge/commit/df46f645b99c757059d80e73dd45f1586a4990c1))

## [1.25.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.25.0...v1.25.1) (2026-07-17)


### Bug Fixes

* **usage:** locate claude in ~/.local/bin; drop stale codex tiers ([#132](https://github.com/StackOneHQ/stack-nudge/issues/132)) ([6468b9f](https://github.com/StackOneHQ/stack-nudge/commit/6468b9f504162118cb041a5f17d11accd85d05c0))

## [1.25.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.24.0...v1.25.0) (2026-07-15)


### Features

* **panel:** timed global mute + CLI-only Claude usage probe ([#130](https://github.com/StackOneHQ/stack-nudge/issues/130)) ([da9e5d6](https://github.com/StackOneHQ/stack-nudge/commit/da9e5d6070aaebf41ba107a80fa47a9ecd74fa44))

## [1.24.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.23.2...v1.24.0) (2026-07-13)


### Features

* **voice:** global speak-selection hotkey + Settings row ([#127](https://github.com/StackOneHQ/stack-nudge/issues/127)) ([9d7da6a](https://github.com/StackOneHQ/stack-nudge/commit/9d7da6a34d149d4daf9c727d1a5a0bf9bd5d2b44))


### Bug Fixes

* **voice:** bump bundled stackvox floor to 0.10.0 ([#128](https://github.com/StackOneHQ/stack-nudge/issues/128)) ([9585691](https://github.com/StackOneHQ/stack-nudge/commit/95856915eac31736c99d8ff274e431a8cc30ae35))

## [1.23.2](https://github.com/StackOneHQ/stack-nudge/compare/v1.23.1...v1.23.2) (2026-07-10)


### Bug Fixes

* **sessions:** recognise iTermServer daemon so focus works ([#116](https://github.com/StackOneHQ/stack-nudge/issues/116)) ([0cb2351](https://github.com/StackOneHQ/stack-nudge/commit/0cb2351a6b88b61198be1aa13d422538309a1a3d))
* **update:** restart the stackvox daemon after an app update ([#124](https://github.com/StackOneHQ/stack-nudge/issues/124)) ([3acab5f](https://github.com/StackOneHQ/stack-nudge/commit/3acab5f3624519754528c50a35b8e40a765a24d9))
* **voice:** bump bundled stackvox floor to 0.9.0 ([#125](https://github.com/StackOneHQ/stack-nudge/issues/125)) ([9a2918b](https://github.com/StackOneHQ/stack-nudge/commit/9a2918be52e51b3130e601e818b0c795efbe70ec))

## [1.23.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.23.0...v1.23.1) (2026-07-09)


### Bug Fixes

* **voice:** bump bundled stackvox floor to 0.7.0 ([#122](https://github.com/StackOneHQ/stack-nudge/issues/122)) ([929f9de](https://github.com/StackOneHQ/stack-nudge/commit/929f9de63d52b748a54b20fb9270cf55a0f8a04d))

## [1.23.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.22.0...v1.23.0) (2026-07-03)


### Features

* **settings:** nudge when runtime permissions aren't all granted ([#120](https://github.com/StackOneHQ/stack-nudge/issues/120)) ([3233f6f](https://github.com/StackOneHQ/stack-nudge/commit/3233f6f5b032e7ac316c33a212e139215ea4814b))

## [1.22.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.21.0...v1.22.0) (2026-07-02)


### Features

* **ui:** use StackOne brand mark instead of bell icons ([#118](https://github.com/StackOneHQ/stack-nudge/issues/118)) ([8dfda33](https://github.com/StackOneHQ/stack-nudge/commit/8dfda339a3ac7436eba3e800ee889e9503f582bb))

## [1.21.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.20.3...v1.21.0) (2026-07-01)


### Features

* **panel:** jump to top/bottom with cmd+up/down ([#114](https://github.com/StackOneHQ/stack-nudge/issues/114)) ([f0d0082](https://github.com/StackOneHQ/stack-nudge/commit/f0d0082612bc3482d096e16986a1a05970aeb716))


### Bug Fixes

* harden phrase pipeline, validate IPC fifo_path, fix 'O'-key orphan ([#103](https://github.com/StackOneHQ/stack-nudge/issues/103)) ([97c443f](https://github.com/StackOneHQ/stack-nudge/commit/97c443f708a567ec7133af01dec31a31266defb6))
* **tickets:** scroll viewport on cmd+up/down jump ([#117](https://github.com/StackOneHQ/stack-nudge/issues/117)) ([6e22d30](https://github.com/StackOneHQ/stack-nudge/commit/6e22d303bc57c77aa01c3423730a738edce8e9f2))
* **tickets:** smooth cursor nav ([#113](https://github.com/StackOneHQ/stack-nudge/issues/113)) ([ab68d8c](https://github.com/StackOneHQ/stack-nudge/commit/ab68d8cddde450a29081af304df6c8600f34ea29))

## [1.20.3](https://github.com/StackOneHQ/stack-nudge/compare/v1.20.2...v1.20.3) (2026-07-01)


### Bug Fixes

* **quota:** read Claude quota via `claude /usage` instead of keychain ([#111](https://github.com/StackOneHQ/stack-nudge/issues/111)) ([d82ff77](https://github.com/StackOneHQ/stack-nudge/commit/d82ff77e7e7768bc0844b9646e6c88633df1c81f))

## [1.20.2](https://github.com/StackOneHQ/stack-nudge/compare/v1.20.1...v1.20.2) (2026-06-24)


### Bug Fixes

* **widget:** layout polish + accent color presets ([#108](https://github.com/StackOneHQ/stack-nudge/issues/108)) ([840d1d5](https://github.com/StackOneHQ/stack-nudge/commit/840d1d52632b3608509681f8b962c28f9e5c0530))

## [1.20.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.20.0...v1.20.1) (2026-06-19)


### Bug Fixes

* **panel:** honor explicit Quit; align side text with gauge center ([#106](https://github.com/StackOneHQ/stack-nudge/issues/106)) ([d64b1cc](https://github.com/StackOneHQ/stack-nudge/commit/d64b1cccdfdadb8c0facd85e29d1bae54abc3aba))

## [1.20.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.19.2...v1.20.0) (2026-06-17)


### Features

* **widget:** mini Usage widget + per-session mute + question-vs-approval split ([#104](https://github.com/StackOneHQ/stack-nudge/issues/104)) ([55e699f](https://github.com/StackOneHQ/stack-nudge/commit/55e699f9a72b66b625f41bddfd8e5c7bc9ebd5ff))

## [1.19.2](https://github.com/StackOneHQ/stack-nudge/compare/v1.19.1...v1.19.2) (2026-06-17)


### Bug Fixes

* **install:** pkill the correct app path on reinstall ([#101](https://github.com/StackOneHQ/stack-nudge/issues/101)) ([49df5e3](https://github.com/StackOneHQ/stack-nudge/commit/49df5e38056c20e17009c5a479939d7001ac7498))
* resolve permission deny across panel and banner ([#100](https://github.com/StackOneHQ/stack-nudge/issues/100)) ([7977ee7](https://github.com/StackOneHQ/stack-nudge/commit/7977ee78617031dd09d24f53153572941df0bffc))

## [1.19.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.19.0...v1.19.1) (2026-06-17)


### Bug Fixes

* security & correctness hardening from deep-dive audit ([#98](https://github.com/StackOneHQ/stack-nudge/issues/98)) ([4b65ef2](https://github.com/StackOneHQ/stack-nudge/commit/4b65ef27fb64dfbbf5d7aa1c228bf3c247ea456b))

## [1.19.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.18.0...v1.19.0) (2026-06-12)


### Features

* **tickets:** accumulate context tokens across compactions ([#96](https://github.com/StackOneHQ/stack-nudge/issues/96)) ([dcbfc56](https://github.com/StackOneHQ/stack-nudge/commit/dcbfc56f6735d4c0495b41e3e582b5988bb8aaa4))
* **tickets:** group unticketed sessions by repo ([#95](https://github.com/StackOneHQ/stack-nudge/issues/95)) ([f250a0c](https://github.com/StackOneHQ/stack-nudge/commit/f250a0c07edcc3be1f72307950d4e48a8228defb))

## [1.18.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.17.0...v1.18.0) (2026-06-12)


### Features

* **settings:** keep panel open when empty + data-driven Settings rows ([#92](https://github.com/StackOneHQ/stack-nudge/issues/92)) ([aa5256c](https://github.com/StackOneHQ/stack-nudge/commit/aa5256cfc473f12eb1668043d7ba39475812b8f7))

## [1.17.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.16.1...v1.17.0) (2026-06-10)


### Features

* **gh-pr-linking:** link prs to gh via device mode login oauth app ([#88](https://github.com/StackOneHQ/stack-nudge/issues/88)) ([ac0ec00](https://github.com/StackOneHQ/stack-nudge/commit/ac0ec00d97ff8396dabe6e83a16f38d02cf9e8e3))
* **git-snapshot:** check diff and branch status for session branches ([#87](https://github.com/StackOneHQ/stack-nudge/issues/87)) ([be1c84e](https://github.com/StackOneHQ/stack-nudge/commit/be1c84e678c6125b186d6e2c72a9359c88595bd2))
* **tickets-lifecycle:** enforce ticket lifecycle & gh disconnect ([#89](https://github.com/StackOneHQ/stack-nudge/issues/89)) ([c2610fd](https://github.com/StackOneHQ/stack-nudge/commit/c2610fde314a5daa0b68a4a8e2dd3dc2b6aa697a))
* **token-count:** add Tickets tab for per-ticket usage ([#86](https://github.com/StackOneHQ/stack-nudge/issues/86)) ([85620f0](https://github.com/StackOneHQ/stack-nudge/commit/85620f057d6f4bf71208690519108ad28e1ac92a))
* **token-count:** store token counts against branch and ticket ([#84](https://github.com/StackOneHQ/stack-nudge/issues/84)) ([b0622f2](https://github.com/StackOneHQ/stack-nudge/commit/b0622f2c3a7fff098f4916482a41fbe64c8ce3ac))

## [1.16.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.16.0...v1.16.1) (2026-06-09)


### Bug Fixes

* **energy:** reduce idle widget rendering and session polling overhead ([#81](https://github.com/StackOneHQ/stack-nudge/issues/81)) ([443dc6a](https://github.com/StackOneHQ/stack-nudge/commit/443dc6a29d1591785e758c8d9d174d2b8f1b9e71))

## [1.16.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.15.1...v1.16.0) (2026-06-08)


### Features

* **agy-status:** handle the agy activity status in the sessions tab ([052feca](https://github.com/StackOneHQ/stack-nudge/commit/052feca6ea3198ab9fd99e22751e6d86f71a0e49))
* **agy-status:** handle the agy activity status in the sessions tab ([cc8c7e0](https://github.com/StackOneHQ/stack-nudge/commit/cc8c7e016047a867358512d707e660097e23be5e))
* **usage:** add codex and agy usage visibility ([e41f018](https://github.com/StackOneHQ/stack-nudge/commit/e41f0184197d363e187d8ab1e44c7b21f64aefeb))
* **usage:** add codex and agy usage visibility ([29ca6cd](https://github.com/StackOneHQ/stack-nudge/commit/29ca6cd9c6d315fbe60a4a50564557caa4c636c9))

## [1.15.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.15.0...v1.15.1) (2026-06-08)


### Bug Fixes

* **codex-integration:** context row now persists ([04e48cf](https://github.com/StackOneHQ/stack-nudge/commit/04e48cf2ca84a1c200822aa7a808b598e7ee50c6))
* **codex-integration:** context row now persists ([227655a](https://github.com/StackOneHQ/stack-nudge/commit/227655a340d030748d1e2768bea222308ed9b721))

## [1.15.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.14.2...v1.15.0) (2026-06-08)


### Features

* **widget:** mascot reactions — event arrivals, idle loops, drag, quota stress ([2b97d45](https://github.com/StackOneHQ/stack-nudge/commit/2b97d45d8ec72c826b4386f153013021fdcd73ef))


### Bug Fixes

* **hygiene:** clean up update tempdirs and stale Claude session sidecars ([db8c8cc](https://github.com/StackOneHQ/stack-nudge/commit/db8c8ccb97745f9825748ee3a7c874dd6d48ed13))
* **panel:** row-nav wrap bug, Esc on Permissions window, expand flicker ([a432b9f](https://github.com/StackOneHQ/stack-nudge/commit/a432b9fbb90ee919cd36f812cf620af1318e4dc5))
* **updater:** clean up StackNudge.app.old after successful relaunch ([6f273c2](https://github.com/StackOneHQ/stack-nudge/commit/6f273c2902a0294d50edecbffae621493cd1b432))

## [1.14.2](https://github.com/StackOneHQ/stack-nudge/compare/v1.14.1...v1.14.2) (2026-06-04)


### Bug Fixes

* **1.14.2:** per-session event cap, banner-gate alerts, pin overrides widget ([00111dd](https://github.com/StackOneHQ/stack-nudge/commit/00111ddbc94050278634d28808573156d49891e8))
* **compact:** solid urgency color on quota rings, no wrap-around ([a408e10](https://github.com/StackOneHQ/stack-nudge/commit/a408e10a1457c81ba7662c2c7056cedaa154fb33))
* **events:** raise event history cap from 5 to 20 ([312bda5](https://github.com/StackOneHQ/stack-nudge/commit/312bda50402946546895d5f433e740df5eec783f))

## [1.14.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.14.0...v1.14.1) (2026-06-02)


### Features

* **widget:** Settings → Widget toggle (default on) ([36aae98](https://github.com/StackOneHQ/stack-nudge/commit/36aae98170995246c773851af1c038c6f5bf3c28))


### Bug Fixes

* **sessions:** start polling at app launch, not Sessions tab onAppear ([f8374e1](https://github.com/StackOneHQ/stack-nudge/commit/f8374e13cfb5ef6c87f139b53481d994a14d831e))
* **updater:** explicit bundle relaunch + post-update render order ([eab3ab4](https://github.com/StackOneHQ/stack-nudge/commit/eab3ab455fd616ed6fae8e03892e78fa8269f091))
* **widget:** rename Pill→Widget opacity; toggle-on keeps panel expanded ([533c85d](https://github.com/StackOneHQ/stack-nudge/commit/533c85de33965e89789be04ccbd301147994431a))

## [1.14.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.13.0...v1.14.0) (2026-06-02)


### Features

* **compact:** more mascot hover reactions ([f4a8712](https://github.com/StackOneHQ/stack-nudge/commit/f4a871208face993c770e1f04aa9c0b3993bb8b6))
* **compact:** Settings → Widget → Pill opacity (40/60/80/100%) ([4cdf47b](https://github.com/StackOneHQ/stack-nudge/commit/4cdf47bb3f0e8b1554d825f148c864381a890f75))


### Bug Fixes

* **compact:** banner-veto, pill opacity, mascot reactions, post-update expand ([f7c0262](https://github.com/StackOneHQ/stack-nudge/commit/f7c02624479313927404e955524535e9044b8fb6))
* **compact:** banner-window veto, quota toggle, mascot hover, menu hotkey ([fb1bad6](https://github.com/StackOneHQ/stack-nudge/commit/fb1bad641c4ff6053b5a9b1c823ede0d71f08331))
* **compact:** blur corner radius, draggable full panel, expand on post-update ([264d79a](https://github.com/StackOneHQ/stack-nudge/commit/264d79ac08e75a3b52fab07c75bc6192a17e03d2))

## [1.13.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.12.1...v1.13.0) (2026-06-01)


### Features

* compact pill widget with mascots, ring gauge, drag-snap ([55af219](https://github.com/StackOneHQ/stack-nudge/commit/55af219702cc9c382c11824a50f8cd3c58413fb2))
* **compact:** bigger gauge + mascot, pending-count headline, contentMinSize fix ([670b60a](https://github.com/StackOneHQ/stack-nudge/commit/670b60a79cebf74d5ae187b9db738ab4d963fcba))
* **compact:** mascot picker, always-on widget, M expands from pill, fix overflow ([24e0323](https://github.com/StackOneHQ/stack-nudge/commit/24e03231db5a147a030cec1510a5f296f296bc53))
* **compact:** pinned widget mode with bot mascot, ring gauge, drag-snap ([fc909bb](https://github.com/StackOneHQ/stack-nudge/commit/fc909bb0dabfd3d8fe3861c95ef06048279db94c))


### Performance Improvements

* **compact:** pause decorative animations during drag ([9220d1e](https://github.com/StackOneHQ/stack-nudge/commit/9220d1eb7b05297747c9508a4e89bc60c00b9191))

## [1.12.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.12.0...v1.12.1) (2026-05-27)


### Bug Fixes

* **activator:** correct iTerm2 session-id match + AX-raise specific Cursor window ([d1e5226](https://github.com/StackOneHQ/stack-nudge/commit/d1e5226de503ee47123a7660ee306b8424ef7c33))
* **activator:** route Cursor/VSCode CLI through captured IPC socket ([688641a](https://github.com/StackOneHQ/stack-nudge/commit/688641ade090a0f53cea2145f3cfb27233d90ec5))
* **activator:** route iTerm2 click-to-focus via ITERM_SESSION_ID ([ad34ae4](https://github.com/StackOneHQ/stack-nudge/commit/ad34ae4cdde6ff7d8c8613e8daeaa2d853186f05))
* **events:** dedupe hooks fired twice within 2s ([9a3d846](https://github.com/StackOneHQ/stack-nudge/commit/9a3d84628aa9c84aee4e61f14488ba046b9efc4a))
* **panel:** banner title includes session name; approve keeps panel open when more events remain ([fcb763f](https://github.com/StackOneHQ/stack-nudge/commit/fcb763f3e79c2f488cde1cffdeee3782f96cb394))
* **permissions:** use real AppleEvent to trigger Automation prompt ([33914d8](https://github.com/StackOneHQ/stack-nudge/commit/33914d882a423e540bd9c254bfdcf4217d6d6709))
* quota keychain prompts, permission reset, banner quality, multi-window activation ([e335ee6](https://github.com/StackOneHQ/stack-nudge/commit/e335ee6eeae7f71ff1583fcf84f00d251bbe49db))
* **quota:** prefer ~/.claude/.credentials.json over keychain when present ([32df863](https://github.com/StackOneHQ/stack-nudge/commit/32df863a65d307ee8cc6b9db00da9cadea141832))

## [1.12.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.11.0...v1.12.0) (2026-05-26)


### Features

* **sessions:** display per-session context-window usage from Claude Code transcripts ([24145bc](https://github.com/StackOneHQ/stack-nudge/commit/24145bc570ad6fb959514ae2b422757979a2a6ad))
* **sessions:** live names, busy/idle status, proactive context alerts ([ed2e0e8](https://github.com/StackOneHQ/stack-nudge/commit/ed2e0e8dbde6c44ae6f9ba755cd6d5050d7a04c1))
* **sessions:** per-session context tracking + live names, busy/idle, context alerts ([6a397b3](https://github.com/StackOneHQ/stack-nudge/commit/6a397b3b2c8cdfee5bd3544044f8b237b3621e78))
* **sessions:** sort by activity (busy first, then last-active desc) ([fbf7b6d](https://github.com/StackOneHQ/stack-nudge/commit/fbf7b6ddd70d5a926a24f4478d98f954926c652c))


### Bug Fixes

* **sessions:** tokens-only display + PID-based event→session matching ([662be77](https://github.com/StackOneHQ/stack-nudge/commit/662be77d3558c2629bfd98b66cb5e7c47cd6a16a))

## [1.11.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.10.0...v1.11.0) (2026-05-26)


### Features

* **settings:** "Check for updates…" action + lower default interval to 2h ([39fe656](https://github.com/StackOneHQ/stack-nudge/commit/39fe6565037790fcfd3f7923aaa8ef8456d3483d))
* **settings:** dim gated rows when their controlling toggle is off ([8c19f08](https://github.com/StackOneHQ/stack-nudge/commit/8c19f08336b34beb1c0574241f9d021e92378f3d))
* **settings:** move "Voice notifications" into the Voice section ([7a3cb2a](https://github.com/StackOneHQ/stack-nudge/commit/7a3cb2a6cfbd4fe0ee3ae29e932376c9aa995a2e))
* **settings:** transient feedback on "Check for updates" action ([4b4fdbc](https://github.com/StackOneHQ/stack-nudge/commit/4b4fdbc883647689575e12256156c09dbf2ebae1))


### Bug Fixes

* Settings polish: check-for-updates, faster update interval, gated-row dimming, voice section reshuffle ([63f2b26](https://github.com/StackOneHQ/stack-nudge/commit/63f2b26e2f6c6999ec7d593f522062144e51a7aa))
* **settings:** always surface check-for-updates result in the row ([ad66a5d](https://github.com/StackOneHQ/stack-nudge/commit/ad66a5ddc541e1005cd085596a883729e357b97d))
* **settings:** render value text on action rows ([1a10085](https://github.com/StackOneHQ/stack-nudge/commit/1a10085314897962567583e24c42267658e39d95))

## [1.10.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.9.1...v1.10.0) (2026-05-26)


### Features

* Post-launch polish: launch-at-login toggle + OAuth token caching ([2975466](https://github.com/StackOneHQ/stack-nudge/commit/2975466f20297d92373e8fa1d69dfd7045138663))
* **settings:** add "Launch at login" toggle (on by default) ([4419c70](https://github.com/StackOneHQ/stack-nudge/commit/4419c7097a0534668864e2ed557fa1492b0982a9))
* **settings:** quota tracking toggle, poll frequency cycle, release notes action ([d2c89a8](https://github.com/StackOneHQ/stack-nudge/commit/d2c89a8e226001e7880a0a37340b71eb1166a1b9))
* **usage:** explicit empty state when quota tracking is disabled ([479c24a](https://github.com/StackOneHQ/stack-nudge/commit/479c24adeb0a3eb1a08ddf1575728f16f4ff26ac))
* **usage:** pause/resume keystroke for quota tracking ([c7e251a](https://github.com/StackOneHQ/stack-nudge/commit/c7e251a41f2b2df68d9ff281ead9c912eafe540d))
* **usage:** sync-now keystroke + richer footer status ([a57bcec](https://github.com/StackOneHQ/stack-nudge/commit/a57bcec63976e3f95b946a02f08c431c58b3af1a))


### Bug Fixes

* **usage:** cache OAuth token in memory to reduce keychain prompts ([d2db552](https://github.com/StackOneHQ/stack-nudge/commit/d2db5523c9e70a793da5033772bdc81cb7aa9762))

## [1.9.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.9.0...v1.9.1) (2026-05-22)


### Bug Fixes

* trigger release for README + integration changes since v1.9.0 ([385e128](https://github.com/StackOneHQ/stack-nudge/commit/385e128aefb36681689a82541b9fc622876dcc93))

## [1.9.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.8.0...v1.9.0) (2026-05-20)


### Features

* auto-wire Codex and Gemini CLI hooks; honest README support table ([96b94cb](https://github.com/StackOneHQ/stack-nudge/commit/96b94cb63effc9a8a7daef41b6d00614d4b1dce0))
* surface unwired agents in Settings + one-click reconciliation ([cbbf5e9](https://github.com/StackOneHQ/stack-nudge/commit/cbbf5e9aa1f79828a533de2f2b1445f0c11313c1))


### Bug Fixes

* Codex + Gemini auto-wire, agent reconciliation banner, banner-flash fix ([362a340](https://github.com/StackOneHQ/stack-nudge/commit/362a3407d6b2b2c4880e751b4693c4ef35823f1c))
* Gemini hook timeout is milliseconds, not seconds ([c143d89](https://github.com/StackOneHQ/stack-nudge/commit/c143d893e452b089ec19dd44a71b45bfc3442ccd))
* kill the panel flash on banner click ([ae1f37b](https://github.com/StackOneHQ/stack-nudge/commit/ae1f37b8558f0fdae89a7d158796bd910d95733c))

## [1.8.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.7.2...v1.8.0) (2026-05-20)


### Features

* switch Ghostty tabs on banner click via AppleScript bridge ([0cc97b9](https://github.com/StackOneHQ/stack-nudge/commit/0cc97b95046b60629dbce961504bcef5fbd9423c))


### Bug Fixes

* switch Ghostty tabs on banner click ([8df1405](https://github.com/StackOneHQ/stack-nudge/commit/8df1405b73803da33f76bb8eef122b6b65c5a3b4))

## [1.7.2](https://github.com/StackOneHQ/stack-nudge/compare/v1.7.1...v1.7.2) (2026-05-19)


### Bug Fixes

* invoke stackvox via python3 to bypass pip's baked-in shebang ([f035d60](https://github.com/StackOneHQ/stack-nudge/commit/f035d60d21708feb53316c5277b4b3989272de21))
* **usage:** bound ScrollView height + show indicators ([112b272](https://github.com/StackOneHQ/stack-nudge/commit/112b2720a2771c88450f58ef43a361f0feea62be))
* voice broken on user machines + Usage view scroll clipping ([3da4bf5](https://github.com/StackOneHQ/stack-nudge/commit/3da4bf5126954e89bf2a20cb7e3bba8aa5d30abb))

## [1.7.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.7.0...v1.7.1) (2026-05-19)


### Bug Fixes

* **ci:** manual workflow_dispatch fallback for release.yml ([c978b63](https://github.com/StackOneHQ/stack-nudge/commit/c978b6381b4d9a583644c7bc05c73ed5e94b9e86))
* **ci:** swap PAT for workflow_dispatch fallback ([950d4fe](https://github.com/StackOneHQ/stack-nudge/commit/950d4feed9e7f0bb8accefd9a85921b775f0fe5f))
* **ci:** use PAT in release-please so tag push triggers release.yml ([2a8872d](https://github.com/StackOneHQ/stack-nudge/commit/2a8872d77ec4befe46cacfc76400057c12f7beff))

## [1.7.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.6.0...v1.7.0) (2026-05-19)


### Features

* add Sound toggle in Settings ([f0d44a0](https://github.com/StackOneHQ/stack-nudge/commit/f0d44a082f984566e84288ed394ab8e6aa35dc35))
* Bootstrap UI + first-launch wizard + Settings uninstall row ([f8d796e](https://github.com/StackOneHQ/stack-nudge/commit/f8d796e1c624ce2320f41f8aa704181e8437e0d3))
* Bootstrap.swift core install/uninstall logic ([f7efc06](https://github.com/StackOneHQ/stack-nudge/commit/f7efc061c55660c15b6ecf13912d19b724c8d8a4))
* move audio + voice from notify.sh into the app ([571ccb3](https://github.com/StackOneHQ/stack-nudge/commit/571ccb31ce8fd660c7ce6eca72704f49c5043d1b))
* native Mac install — signed releases + self-install/uninstall + artifact auto-update ([6ec86fd](https://github.com/StackOneHQ/stack-nudge/commit/6ec86fded3c0919d84bab7041e3c0f758bd2bbcd))
* Updater downloads + atomic-swaps signed release artifact ([63bdde2](https://github.com/StackOneHQ/stack-nudge/commit/63bdde2e6f9f23ed950c33df230db2f25b4bfe26))
* voice model download UI + integrity checks ([82fc16a](https://github.com/StackOneHQ/stack-nudge/commit/82fc16a6c47194495ff14a060bd381f2db5d8b3a))


### Bug Fixes

* **ci:** exclude entitlements.plist from SPM + forward win_title ([d1469be](https://github.com/StackOneHQ/stack-nudge/commit/d1469be16a86a605ad196260afdf665e7a3644b3))
* panel auto-resize, dup-instance on reopen, quota alert spam ([9102681](https://github.com/StackOneHQ/stack-nudge/commit/91026819bed7758f7843393d9e12d0a7e6e5264b))

## [1.6.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.5.0...v1.6.0) (2026-05-14)


### Features

* quota tracking via /api/oauth/usage ([6bad9a7](https://github.com/StackOneHQ/stack-nudge/commit/6bad9a7d59230c5eafbe90e30168df9a58fbeeee))
* quota tracking via /api/oauth/usage ([4b69002](https://github.com/StackOneHQ/stack-nudge/commit/4b6900261549359499f7eb23ca4b74f5852abb82))

## [1.5.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.4.2...v1.5.0) (2026-05-12)


### Features

* in-app auto-updater ([aa30bb9](https://github.com/StackOneHQ/stack-nudge/commit/aa30bb9ea70b2532133e70ecdb40270c55796744))
* in-app auto-updater ([d4e4e98](https://github.com/StackOneHQ/stack-nudge/commit/d4e4e98df2ef874c27de5a4c09985140d3142881))

## [1.4.2](https://github.com/StackOneHQ/stack-nudge/compare/v1.4.1...v1.4.2) (2026-05-12)


### Bug Fixes

* report correct CFBundleShortVersionString in installed bundles ([54f9815](https://github.com/StackOneHQ/stack-nudge/commit/54f9815774b6830bcc533311f4dd45e2acebaaeb))
* report correct CFBundleShortVersionString in installed bundles ([1bb25c5](https://github.com/StackOneHQ/stack-nudge/commit/1bb25c55f5639647ee026800dc628290addbaca3))

## [1.4.1](https://github.com/StackOneHQ/stack-nudge/compare/v1.4.0...v1.4.1) (2026-05-06)


### Bug Fixes

* open panel on the screen with the cursor ([56daeb4](https://github.com/StackOneHQ/stack-nudge/commit/56daeb44b6395782a2a91861eee9a48c1caf013f))
* open the panel on the screen with the cursor, not the main display ([a2ac086](https://github.com/StackOneHQ/stack-nudge/commit/a2ac086ab5e38c3f404d8ae82c22efa5005f509b))

## [1.4.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.3.0...v1.4.0) (2026-05-01)


### Features

* customisable voice phrase pools ([a475922](https://github.com/StackOneHQ/stack-nudge/commit/a475922b1385ba2926a8ae9b3648d2b6ba5ebe32))
* customisable voice phrase pools ([6d66495](https://github.com/StackOneHQ/stack-nudge/commit/6d664956fe9b842eaa606014d8e47d224aef814a))

## [1.3.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.2.0...v1.3.0) (2026-05-01)


### Features

* fire a welcome notification at end of install ([08b2621](https://github.com/StackOneHQ/stack-nudge/commit/08b2621926bc4b8eb1ab6027b154070a50de8563))
* install hardening + first-run welcome screen + about footer ([3e93dd3](https://github.com/StackOneHQ/stack-nudge/commit/3e93dd3263aac35b73a4a0d815e80e03f76c71b2))
* opt-in permissions flow + cleaner welcome UX ([37e04df](https://github.com/StackOneHQ/stack-nudge/commit/37e04df9dbe98eea11a25444de21a4a7ceba9536))
* snooze permission events (5 / 15 min) ([761c349](https://github.com/StackOneHQ/stack-nudge/commit/761c349410f425307dada2a925bb93c66e82a433))
* snooze permission events for 5 or 15 minutes ([f15970a](https://github.com/StackOneHQ/stack-nudge/commit/f15970a96ba4575df72eac01a49867177a8ca4f9))
* space activates settings rows alongside enter ([a6870cd](https://github.com/StackOneHQ/stack-nudge/commit/a6870cde483c576945249ef4d99ab5f68bb02abe))


### Bug Fixes

* install hardening + first-run welcome + about footer ([40e9d0a](https://github.com/StackOneHQ/stack-nudge/commit/40e9d0ac2e3b941eb4fa33703d104b914198d1a1))

## [1.2.0](https://github.com/StackOneHQ/stack-nudge/compare/v1.1.2...v1.2.0) (2026-04-30)


### Features

* **#18:** detect Zed as a host editor ([e672ca2](https://github.com/StackOneHQ/stack-nudge/commit/e672ca2c080023f431b7a0ef44b7ea1fc42dbe4e))
* add mute-when-focused toggle ([b9286cc](https://github.com/StackOneHQ/stack-nudge/commit/b9286ccbcd3642d8a152bea1d56dc8468a8cb6dd))
* add mute-when-focused toggle (+ make-dev watcher fix) ([64d70e3](https://github.com/StackOneHQ/stack-nudge/commit/64d70e3702050afe9bd7179ffa123cae77d21fe5))
* add pin panel toggle (auto-hide on focus loss when off) ([b4c4cc7](https://github.com/StackOneHQ/stack-nudge/commit/b4c4cc75de2bf1205d9ac168e8d434c564aab40e))
* blocking permission hook with FIFO-based approval ([84baaea](https://github.com/StackOneHQ/stack-nudge/commit/84baaeaf9c0dd86e85f69a41d42ee873d0f8d868))
* blocking permission hook with FIFO-based approval ([3e1265e](https://github.com/StackOneHQ/stack-nudge/commit/3e1265ecaed73d78bcae2964e3097a8f7a8aa95c))
* bundle StackVox TTS engine into stack-nudge ([dfba23e](https://github.com/StackOneHQ/stack-nudge/commit/dfba23e1bb77c459db5c2e1ce768c6c691e8575e))
* bundle StackVox TTS engine into stack-nudge ([46749a3](https://github.com/StackOneHQ/stack-nudge/commit/46749a3c2504df31ccd3f826004d34d12c8ec9f3))
* detect Zed as a host editor (closes [#18](https://github.com/StackOneHQ/stack-nudge/issues/18)) ([a8c5e5b](https://github.com/StackOneHQ/stack-nudge/commit/a8c5e5bc28f71ee42c7b567e96219d506bd32555))
* hotkey recorder, AX terminal-pane focus, config file watcher ([f201f1b](https://github.com/StackOneHQ/stack-nudge/commit/f201f1b1583864bf0d0f664eee892331d268aa25))
* keyboard-native floating panel ([938d657](https://github.com/StackOneHQ/stack-nudge/commit/938d6576235f86ea8af78e4f1842ba35ed41a5cf))
* keyboard-native floating panel ([94b42d5](https://github.com/StackOneHQ/stack-nudge/commit/94b42d540a3aadae7d33e975b44f8e489b12daaa))
* keyboard-native panel with sessions, settings, voice phrases ([75cf450](https://github.com/StackOneHQ/stack-nudge/commit/75cf450443465349500122c542f1519f2f955183))
* per-language voice phrases, AX terminal focus, polish + refactor ([a00825e](https://github.com/StackOneHQ/stack-nudge/commit/a00825e957ed206cf4b8baca410bebc52c230331))
* sessions, in-panel settings, and PID/session enrichment ([d0c8beb](https://github.com/StackOneHQ/stack-nudge/commit/d0c8beb9949a16910365b6658c419a46f5da0ccf))
* sessions, in-panel settings, and PID/session enrichment ([fed1c70](https://github.com/StackOneHQ/stack-nudge/commit/fed1c7093c70fb15ff03406ba12d6e9a2681a85b))


### Bug Fixes

* **#11:** make Python &lt;3.10 install failure visible ([ac2fe4a](https://github.com/StackOneHQ/stack-nudge/commit/ac2fe4ad881b3312f4df36c506ae50c700c2f4b2))
* **#12:** replace stale stack-nudge hook entries on upgrade ([379d540](https://github.com/StackOneHQ/stack-nudge/commit/379d5404b70f1a0e02b4434d2bef06d8639e9de7))
* auto-reinitialize audio on output device change ([aa3a7f4](https://github.com/StackOneHQ/stack-nudge/commit/aa3a7f4956f475fc28b2ab68859bb130c201a76c))
* auto-reinitialize audio when output device changes (earbuds/speakers) ([c3c7990](https://github.com/StackOneHQ/stack-nudge/commit/c3c7990e06b90891df54502e9a0a58a62dce3d12))
* copy app bundle to ~/Applications and update icon + logo ([46734ce](https://github.com/StackOneHQ/stack-nudge/commit/46734ce3bb7e19165c60d442c8d6e3f0c389370c))
* declare and assign separately to satisfy shellcheck SC2155 ([60e632f](https://github.com/StackOneHQ/stack-nudge/commit/60e632f042b3784a30bc986763378629e44211e2))
* esc closes panel from any tab; preserve active tab on hide ([6b534f6](https://github.com/StackOneHQ/stack-nudge/commit/6b534f681b2918b65eb9528deeae60c34c6931df))
* installer Python detection visibility ([#11](https://github.com/StackOneHQ/stack-nudge/issues/11)) and stale hook cleanup ([#12](https://github.com/StackOneHQ/stack-nudge/issues/12)) ([3c9ed47](https://github.com/StackOneHQ/stack-nudge/commit/3c9ed47b5655265a6e7432b5c2998be9380978f2))
* make dev watcher catches notify.sh + phrases edits ([ebcf747](https://github.com/StackOneHQ/stack-nudge/commit/ebcf747285a764ee4613ac5b97f747d8be541b8d))
* migrate to stackvox 0.3.x unified CLI; voice was silently broken on fresh installs ([68efe9c](https://github.com/StackOneHQ/stack-nudge/commit/68efe9c4200c95467179d2590e9dc1b17cf95912)), closes [#14](https://github.com/StackOneHQ/stack-nudge/issues/14)
* migrate to stackvox 0.4.x unified CLI ([a184b0b](https://github.com/StackOneHQ/stack-nudge/commit/a184b0ba730b8df93d452fced3d68bc3dbe63a32))
* press Enter to approve permission in terminal apps on notification click ([b6d7aaa](https://github.com/StackOneHQ/stack-nudge/commit/b6d7aaab3a8de28ad3739b9132ee47d91708d6ab))
* remove ~/Applications/stack-nudge.app on uninstall ([a1bcc18](https://github.com/StackOneHQ/stack-nudge/commit/a1bcc1874600d7c516eaf03ca841c94afdb49fac))
* remove unused ACTIVATE_IMMEDIATELY variable (shellcheck SC2034) ([2434633](https://github.com/StackOneHQ/stack-nudge/commit/2434633fe932e986c054815ad98cff76de15f208))
* restore STACKNUDGE_ACTIVATE_IMMEDIATELY; document STACKNUDGE_PANEL migration ([349cbe7](https://github.com/StackOneHQ/stack-nudge/commit/349cbe715ee9fa611d12fdf903f26e9bee9f628b))

## [Unreleased]

### Added

- Repo prepared for open-source release: `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, `NOTICE`, this changelog, GitHub issue / PR templates, dependabot config for actions, and a CI workflow that verifies the Swift build and shell scripts on macOS.

## [0.3.0] — 2026-04-30

### Added

- **Tabbed keyboard panel** — Events / Sessions / Settings tabs reachable via `Cmd+1` / `Cmd+2` / `Cmd+3` or the in-panel tab strip.
- **Sessions tab** — live list of running `claude` / `gemini` / `codex` agent processes (including node-hosted variants like `gemini-cli`). Polls `ps` + `lsof` every 3 seconds while visible. Supports focus-source-terminal (⏎), inline rename (`n`), and SIGTERM kill (⌫). Closes #3.
- **Settings tab** — keyboard-driven rows for hotkey, banner / voice toggles, sound picks (with audio preview on cycle), voice picker (with conversational-phrase preview on cycle), speed, plus action shortcuts to permissions / open config / quit.
- **Hotkey recorder** — record a new global hotkey from inside Settings; re-registers live and persists to `~/.stack-nudge/config`. Surfaces an inline error when the OS rejects the combo.
- **Per-pane focus in VS Code / Cursor** — before sending the approval keystroke, the panel walks the editor's accessibility tree to focus the terminal pane labelled with the agent's binary name (claude / gemini / codex). Falls back gracefully if no match.
- **Per-language voice phrase pools** — `phrases/{en,fr,hi,it,pt}.sh` provide event-specific (response / notification) phrasing keyed off the configured Kokoro voice's language prefix. Voice messages now sound like *"unified cloud api is ready for you"* or *"unified cloud api requires a decision"* instead of the literal "Done".
- **Config file watcher** — external edits to `~/.stack-nudge/config` flow back into the running panel without a restart. Re-arms on rename/delete so atomic-save editors don't orphan the watcher.
- **Permissions window** with a Reset & prompt action that clears the TCC entry and triggers macOS's standard grant dialog — recovers the rebuild-invalidates-cdhash gotcha that bites every iteration of an ad-hoc-signed dev build.
- **Voice replaces sound** — when `STACKNUDGE_VOICE=true`, the chime is suppressed across all surfaces so the user doesn't get double-cued.
- **`make dev`** watch-loop for inner-loop development; rebuild + reinstall + bounce in ~2s on any `.swift` / `notify.sh` / `phrases/` save.

### Changed

- Default hotkey switched from `cmd+shift+n` (collides with "New Incognito Window" in browsers, "New Window" in many editors, "New Folder" in Finder) to `cmd+opt+n`.
- stackvox vendored copy removed; `install.sh` now pulls `stackvox>=0.3.0` from PyPI into the venv. The `find_python` helper in `install.sh` selects a Python ≥ 3.10 from common Homebrew paths when the system `python3` is too old.

### Fixed

- Permissions window crash on open (`NSInternalInconsistencyException` from setting both `.canJoinAllSpaces` and `.moveToActiveSpace` on `collectionBehavior`).
- Hotkey recording-mode trap — ↑/↓/Tab now cancel recording so users who entered by mistake aren't stuck.
- Banner suppression when source window is frontmost respects the voice / sound interplay.

## [0.2.0] — 2026-04-25

### Added

- **Keyboard-native floating panel** — opt-in `STACKNUDGE_PANEL=true` runs a persistent daemon that surfaces nudges in a borderless HUD-blur window summoned by global hotkey. Acts on events with the keyboard (↑/↓ select, ⏎ approve / focus, ⌫ dismiss, esc hide).
- **Menu bar bell icon** with quick toggles for banner / voice, links to the panel and config file, and a Quit action.
- **Per-event PID / session enrichment** — `notify.sh` walks the parent process tree on each hook and emits `agent_pid`, `shell_pid`, `terminal_pid`, `terminal_app`, `term_program`, and `session_id` alongside the existing fields. Used by the panel for session correlation.

## [0.1.0] — 2026-04-22

### Added

- Initial release. Supports Claude Code, Cursor, Gemini CLI, and Codex via `notify.sh <agent> <event>`.
- macOS native banners with click-to-focus that route back to the source editor / terminal window. Supported apps: VS Code, Cursor, iTerm2, Warp, Ghostty, Terminal.app.
- Voice notifications via [stackvox](https://github.com/StackOneHQ/stackvox) — bundled and set up automatically by `./install.sh`.
- `STACKNUDGE_ACTIVATE_IMMEDIATELY=true` for click-free editor focus.

[Unreleased]: https://github.com/StackOneHQ/stack-nudge/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/StackOneHQ/stack-nudge/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/StackOneHQ/stack-nudge/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/StackOneHQ/stack-nudge/releases/tag/v0.1.0
