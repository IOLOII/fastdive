// Joins the room of a FaceTime call and hands its sound to Fastdive on this Mac. Fastdive hears,
// thinks and speaks, so no other service gets the words, and no model key is needed here.
import { connect } from 'node:net';
import { fileURLToPath } from 'node:url';
import { AutoSubscribe, ServerOptions, cli, defineAgent } from '@livekit/agents';
import { AudioFrame, AudioSource, AudioStream, LocalAudioTrack, RoomEvent, TrackKind, TrackPublishOptions, TrackSource } from '@livekit/rtc-node';

const RATE = 24000;

// A message is a letter, its length in four bytes, and its bytes. "s" is sound, "w" is a word.
const pack = (kind, body) => {
  const head = Buffer.alloc(5);
  head.write(kind, 0, 'latin1');
  head.writeUInt32BE(body.length, 1);
  return Buffer.concat([head, body]);
};

function reader(take) {
  let rest = Buffer.alloc(0);
  return (data) => {
    rest = Buffer.concat([rest, data]);
    while (rest.length >= 5) {
      const size = rest.readUInt32BE(1);
      if (rest.length < 5 + size) return;
      take(String.fromCharCode(rest[0]), Buffer.from(rest.subarray(5, 5 + size)));
      rest = rest.subarray(5 + size);
    }
  };
}

// Chert marks the room when the caller can hear. Words before that are lost.
const isReady = (metadata) => {
  if (!metadata) return false;
  try {
    const all = JSON.parse(metadata);
    if (all && typeof all === 'object' && 'chert_bridge_ready' in all) return Boolean(all.chert_bridge_ready);
  } catch {}
  return metadata.includes('chert_bridge_ready');
};

export default defineAgent({
  entry: async (ctx) => {
    await ctx.connect(undefined, AutoSubscribe.AUDIO_ONLY);
    const room = ctx.room;
    const source = new AudioSource(RATE, 1, 400);
    const track = LocalAudioTrack.createAudioTrack('fastdive', source);
    await room.localParticipant.publishTrack(track, new TrackPublishOptions({ source: TrackSource.SOURCE_MICROPHONE }));

    // Chert prepares rooms before anybody calls, so Fastdive hears of it only when somebody does.
    const caller = await ctx.waitForParticipant();
    const wire = connect(process.env.FASTDIVE_SOCKET);
    const over = new Promise((done) => {
      wire.on('close', done);
      wire.on('error', (e) => {
        console.error('Fastdive does not answer:', e.message);
        done();
      });
    });
    ctx.addShutdownCallback(async () => wire.destroy());
    const send = (kind, body) => wire.writable && wire.write(pack(kind, body));

    let playing = Promise.resolve();
    let hearing = false;
    const hear = async (remote, rate) => {
      if (hearing || !rate || !remote) return;
      hearing = true;
      for await (const frame of new AudioStream(remote, { sampleRate: rate, numChannels: 1 })) {
        if (!wire.writable) return;
        send('s', Buffer.from(frame.data.buffer, frame.data.byteOffset, frame.data.byteLength));
      }
      hearing = false;
    };

    let rate = 0;
    const voice = () => [...caller.trackPublications.values()].find((p) => p.kind === TrackKind.KIND_AUDIO && p.track)?.track;
    wire.on('data', reader((kind, body) => {
      if (kind === 'w' && body.toString().startsWith('rate ')) {
        rate = Number(body.toString().slice(5));
        void hear(voice(), rate);
      } else if (kind === 's') {
        const samples = new Int16Array(body.buffer.slice(body.byteOffset, body.byteOffset + body.length));
        playing = playing.then(() => source.captureFrame(new AudioFrame(samples, RATE, 1, samples.length))).catch(() => {});
      }
    }));
    room.on(RoomEvent.TrackSubscribed, (remote, _, who) => {
      if (who.identity === caller.identity && remote.kind === TrackKind.KIND_AUDIO) void hear(remote, rate);
    });

    let told = false;
    const ready = () => {
      if (told) return;
      told = true;
      send('w', Buffer.from('ready'));
    };
    if (isReady(room.metadata)) ready();
    room.on(RoomEvent.RoomMetadataChanged, () => isReady(room.metadata) && ready());
    // A caller who speaks can hear too. Fastdive greets nobody twice.
    const left = new Promise((done) => {
      room.on(RoomEvent.ParticipantDisconnected, (who) => who.identity === caller.identity && done());
      room.on(RoomEvent.Disconnected, () => done());
    });
    await Promise.race([over, left]);
    wire.destroy();
    ctx.shutdown('the call is over');
  },
});

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  cli.runApp(new ServerOptions({ agent: fileURLToPath(import.meta.url), agentName: process.env.AGENT_NAME, numIdleProcesses: 1 }));
}
