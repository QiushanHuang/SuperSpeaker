"""Batch silent AirPlay timer turns on the pinned AudioSync source tree."""

import sys
from pathlib import Path


def patched(path, changes):
    text = path.read_text()
    for old, new in changes:
        if text.count(old) != 1:
            raise SystemExit(f"{path.name}: upstream expression changed: {old[:65]}")
        text = text.replace(old, new, 1)
    return text


src = Path(sys.argv[1]).resolve() / "airplay" / "src"
stream = src / "stream.rs"
driver = src / "sender" / "driver.rs"

# An active capture can feed the sender even without an AirPlay speaker.
# Compare the input ring positions, not the signal level or pause flag.
stream_text = patched(stream, [
    ("    /// Whether every frame of the next packet to cut has come from the host.",
     """    /// No receiver, timing step or recent input. Wait for a full 100 ms
    /// of missing frames, including at startup, before batching silence.
    pub(crate) fn can_batch_silence(&self) -> bool {
        self.speakers.is_empty()
            && self.step_due.is_none()
            && self.input.floor().saturating_sub(self.input.written())
                >= u64::from(MIN_LATENCY_FRAMES)
    }

    /// Whether every frame of the next packet to cut has come from the host."""),
])

driver_text = patched(driver, [
    ("/// How often discovery is polled.",
     """/// Keep at least 35 ms of headroom before the shortest timeline
/// restart threshold (100 ms). The host polls discovery every 250 ms.
const SILENT_TURN: Duration = Duration::from_millis(65);
/// How often discovery is polled while active."""),
    ("""        if left > PRECISE_WAIT {
            if let Ok(input) = self.inputs.recv_timeout(left - PRECISE_WAIT) {""",
     """        // Even a short idle wait must wake for a command, including
        // a new connection or shutdown. Keep precise sleeps for playback.
        let reserve = if self.can_batch_silence() {
            Duration::ZERO
        } else {
            PRECISE_WAIT
        };
        if left > reserve {
            if let Ok(input) = self.inputs.recv_timeout(left - reserve) {"""),
    ("""    fn next_deadline(&self, now: Instant) -> Instant {
        let mut next = now + IDLE_TURN;
        if let Some(at) = self.stream.poll_timeout() {
            next = next.min(at);
        }""",
     """    fn can_batch_silence(&self) -> bool {
        self.speakers.is_empty()
            && self.driven.is_empty()
            && self.connects.is_empty()
            && self.pairings.is_empty()
            && self.held.is_empty()
            && self.ptp.is_none()
            && self.stopping.is_none()
            && self.held_events.borrow().is_empty()
            && self.stream.can_batch_silence()
    }

    fn next_deadline(&self, now: Instant) -> Instant {
        let mut next = now + IDLE_TURN;
        let silent = self.can_batch_silence();
        if let Some(at) = self.stream.poll_timeout() {
            // An already overdue cut must not accrue a second idle wait.
            // run_timers still cuts every due packet on the original clock.
            let due = if silent {
                at.min(now) + SILENT_TURN
            } else {
                at
            };
            next = next.min(due);
        }"""),
    ("""        if self.browser.is_some() {
            next = next.min(now + DISCOVERY_POLL);
        }""",
     """        if self.browser.is_some() && !silent {
            next = next.min(now + DISCOVERY_POLL);
        }"""),
    ("    /// Discovery that runs and reports nothing more.",
     """    #[test]
    fn idle_airplay_batches_silence_and_preserves_the_timeline() {
        let start = Instant::now();
        let (stream, mut writer) =
            Stream::new(StreamConfig::default(), SenderClock::new(start), start);
        let (inputs, receiver) = mpsc::channel();
        let (events, _seen) = mpsc::sync_channel(MAX_SENDER_EVENTS);
        let latency = Arc::new(AtomicU32::new(0));
        let mut driver = Driver::new(stream, receiver, inputs, events, latency);
        driver.command(Command::StartDiscovery(Box::new(QuietBrowser)), start);
        let mut now = start;
        for _ in 0..20 {
            now += Duration::from_millis(10);
            driver.run_timers(now);
        }
        for _ in 0..100 {
            let next = driver.next_deadline(now);
            assert_eq!(next - now, SILENT_TURN);
            now = next;
            driver.run_timers(now);
            assert!(driver.stream.poll_event().is_none(), "timeline restarted");
        }
        assert!(driver.stream.next_packet() > 800);
        let due = driver.stream.poll_timeout().unwrap();
        assert_eq!(driver.next_deadline(due + SILENT_TURN), due + SILENT_TURN);
        // Even silent samples from a live capture restore the packet cadence.
        assert_eq!(writer.write_i16(&[0; 882], now), 441);
        assert_eq!(
            driver.next_deadline(now),
            driver.stream.poll_timeout().unwrap()
        );
        // A capture can resume in the middle of a batched wait without
        // signaling the command channel. Its initial blocks must survive.
        for _ in 0..6 {
            now += Duration::from_millis(10);
            assert_eq!(writer.write_i16(&[0; 882], now), 441);
        }
        driver.run_timers(now + Duration::from_millis(5));
        assert_eq!(driver.stream.counters().input_frames_dropped(), 0);
    }

    #[test]
    fn idle_airplay_keeps_connection_and_shutdown_deadlines() {
        let start = Instant::now();
        let (mut driver, _) = kitchen_driver(start);
        let mut now = start;
        for _ in 0..20 {
            now += Duration::from_millis(10);
            driver.stream.handle_timeout(now);
        }
        assert!(driver.stream.can_batch_silence());
        assert_eq!(
            driver.next_deadline(now),
            driver.stream.poll_timeout().unwrap()
        );
        driver.speakers.clear();
        driver.stopping = Some(now + Duration::from_millis(1));
        assert!(!driver.can_batch_silence());
        assert!(driver.next_deadline(now) <= driver.stopping.unwrap());
    }

    /// Discovery that runs and reports nothing more."""),
])

# Validate both pinned files before touching either one.
stream.write_text(stream_text)
driver.write_text(driver_text)
