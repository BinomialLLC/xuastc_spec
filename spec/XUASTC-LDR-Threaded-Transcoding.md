# XUASTC LDR Threaded Transcoding

_New in v3.0._

The transcoder can optionally use multiple threads to transcode one XUASTC LDR image (one mipmap level, layer and face). It's **opt-in**: by default every transcode is single threaded, exactly as before. Different images or files can always be transcoded on different threads at the same time, with or without this feature.

The main source of parallelism is [stripes](XUASTC-LDR-Stripes): the encoder splits large levels of all three XUASTC LDR profiles (Zstd, arithmetic and hybrid) into independently decodable horizontal stripes (up to 8 by default), and the transcoder decodes them in parallel, one task per stripe. A striped full Zstd level also decompresses its Zstd streams in parallel first. Threaded output is always byte-for-byte identical to single threaded output, for any thread count, scheduling order or pool implementation.

This page covers what's specific to XUASTC LDR. The job pool interface and its full contract, and the other source formats that are threaded (XUBC7, plain ASTC LDR, UASTC LDR 4x4, the ETC1S `cDecodeFlagsETC1SHighQualityChromaFiltering` chroma filter pass, the HDR formats, real-time encoding), are documented in [Opt-in Multithreaded Transcoding: the Job Pool](https://github.com/BinomialLLC/basis_universal/wiki/Transcoder-Module-Definitions-and-Classes#opt-in-multithreaded-transcoding-the-job-pool).

## Opting In (C++)

Threading needs both of these:

1. A **global job pool**: implement `basist::transcoder_job_pool` ([transcoder/basisu_transcoder.h](https://github.com/BinomialLLC/basis_universal/blob/master/transcoder/basisu_transcoder.h)) on top of your own thread pool, and set it once with `basist::basisu_transcoder_set_job_pool(&pool)` before starting any transcode that uses it.
2. The decode flag **`cDecodeFlagsAllowJobPool`** (2048) in the `decode_flags` of `ktx2_transcoder::transcode_image_level()` or `basisu_transcoder::transcode_image_level()` (or the lower level transcode calls). Without a global pool the flag is ignored and the transcode runs single threaded.

```cpp
class my_pool : public basist::transcoder_job_pool
{
public:
    uint32_t get_total_threads() const override;  // threads that run tasks, INCLUDING the calling thread (>= 1)
    job_group_handle begin_group() override;       // any value, opaque to the transcoder
    void queue_task(job_group_handle h, job_task_func_ptr pTask, void* pData, uint32_t task_index) override; // can't fail or throw; calls pTask(pData, task_index) once
    void wait_group(job_group_handle h) override;  // returns when every task queued into h has completed
};

my_pool pool;
basist::basisu_transcoder_set_job_pool(&pool);   // once, before the transcodes
...
dec.transcode_image_level(level, layer, face, pOut, out_blocks, fmt, basist::cDecodeFlagsAllowJobPool);
...
basist::basisu_transcoder_set_job_pool(nullptr); // after all transcodes have finished, before destroying the pool
```

The key rules (the [full contract](https://github.com/BinomialLLC/basis_universal/wiki/Transcoder-Module-Definitions-and-Classes#opt-in-multithreaded-transcoding-the-job-pool) is in `basisu_transcoder.h` above `class transcoder_job_pool`):

- Tasks may run in any order, serially or in parallel, inline in `queue_task()`, on workers, or on the thread calling `wait_group()` (work stealing). A fully serial pool is valid. The only guarantee the transcoder needs: when `wait_group(h)` returns, every task queued into group `h` has completed.
- Each transcode uses only its own group, so concurrent opt-in transcodes on different threads are allowed.
- `basisu_transcoder_set_job_pool()` is not thread safe: never call it while an opt-in transcode is in flight on any thread.
- Never opt in from inside a task running on the same pool.
- If you use the low-level `xuastc_ldr_decompress_image*()` callback API with threading, the block callback may be called concurrently for disjoint blocks: it must be thread safe and touch only its own block's output. The init callback is called once, serially, first.

`basisu::transcoder_job_pool_adapter` ([transcoder/basisu_job_pool.h](https://github.com/BinomialLLC/basis_universal/blob/master/transcoder/basisu_job_pool.h), included by `encoder/basisu_enc.h`) adapts `basisu::job_pool` for basisu's own tools. It's for internal use and does not support concurrent opt-in transcodes on one pool: write your own subclass of `basist::transcoder_job_pool` (whose `queue_task()` signature is unchanged). Note that in v3.0 `basisu::transcoder_job_pool_adapter::queue_task()` is declared `noexcept`, so any code subclassing that internal adapter directly must match `noexcept`.

## What Runs in Parallel

| Work | Parallel when |
|---|---|
| Decoding a striped level (any profile, 2 or more stripes), to **any** target format | Always (one task per stripe). Without deblocking, each stripe's output is also packed/encoded to the target format inside its task (except PVRTC1, which decodes to a temporary image and then runs the banded two-phase encode). |
| Zstd decompression of a striped full Zstd level's shared streams | Before the stripe tasks, when the streams give 2 or more tasks: one task per Zstd stream whose decompressed size (its first frame's content size) is >= `BASISU_XUASTC_LDR_MIN_PARALLEL_ZSTD_FRAME_BYTES` (default 2048); the smaller streams are decompressed serially on the calling thread (reusing one `ZSTD_DCtx`) while the pool runs the tasks. Never a single task: if only one stream qualifies, the small streams become the second task, or, if there are none, that stream is decompressed on the calling thread. |
| Zstd decompression of a striped hybrid level's shared side streams | Never: it runs serially before the stripe tasks. |
| Deblocking filter (when CPU deblocking is applied, see [Transcoder Decode Flags](https://github.com/BinomialLLC/basis_universal/wiki/ASTC-and-XUASTC-LDR-Usage-Guide#transcoder-decode-flags)) | In bands of block rows, if the level gives at least 2 bands of >= `BASISU_XUASTC_LDR_MIN_DEBLOCK_BLOCKS_PER_BAND` (default 256) filter blocks. Also for unstriped levels (e.g. files written with `-xuastc_no_stripes`), whose decode itself is single threaded. |
| 4x4 target encode after deblocking | In bands of >= 1024 destination 4x4 blocks. |
| PVRTC1 output (decode, deblocking, then the PVRTC1 encode in two banded phases) | Decode as above; the encode in bands of >= 4096 destination blocks (large levels only). |

**Thresholds.** These `#define`s (in `basisu_transcoder.h`) can be overridden when compiling `basisu_transcoder.cpp`:

- `BASISU_XUASTC_LDR_MIN_THREADED_TRANSCODE_BLOCKS` (default 64): levels with this many source blocks or fewer are always transcoded single threaded.
- `BASISU_XUASTC_LDR_MIN_DEBLOCK_BLOCKS_PER_BAND` (default 256): minimum filter blocks per band for threaded CPU deblocking (a level that gives fewer than 2 bands runs serially).
- `BASISU_XUASTC_LDR_MIN_PARALLEL_ZSTD_FRAME_BYTES` (default 2048): the minimum decompressed size of a Zstd stream that gets its own task in a striped full Zstd level's parallel Zstd decompression (0 = every non-empty stream, 0xFFFFFFFF = none: the streams are then decompressed serially on one reused `ZSTD_DCtx`).

Above the block threshold, the transcoder makes no assumption about the pool's per-task overhead for striped levels: the encoder chose the stripe count (by default roughly 1024-2048 or more blocks per stripe). Every banded phase runs serially when a level gives fewer than 2 bands. A 1-stripe level (e.g. a primed level that isn't split) decodes on the calling thread.

Before any stripe task starts, the transcoder validates the whole container and every stripe's header, and (hybrid and full Zstd) decompresses and size-checks the shared side streams, so a malformed container fails without any task being queued. If a stripe fails while decoding, the other stripe tasks stop at their next block row and the transcode fails (the output buffer's contents are then unspecified, as in a single threaded transcode that fails).

The stripe count caps the parallelism: an 8-stripe level gains little or nothing beyond 8 threads. The full Zstd and hybrid profiles scale somewhat less than the full arithmetic profile, because their Zstd decompression must finish before the stripe tasks start (in parallel for full Zstd levels, serially for hybrid levels).

Use `ktx2_transcoder::get_image_level_num_stripes()` to see how many stripes an image has (`basisu -info` prints it too). All three profiles are striped by default, including the command line tool's default Zstd profile (see [XUASTC LDR Stripes](XUASTC-LDR-Stripes#what-the-reference-encoder-writes) for the stripe count rules and options, and [Compatibility](XUASTC-LDR-Stripes#compatibility): striped files need a v3.0+ transcoder).

## Pure C API and Python

- Pure C / WASI API: `bt_set_job_pool_threads(n)` creates the transcoder's global job pool, and `bt_ktx2_transcode_image_level()` calls passing `BT_DECODE_FLAGS_ALLOW_JOB_POOL` may then use it. See [Pure C API Transcoding: the Job Pool](https://github.com/BinomialLLC/basis_universal/wiki/Pure-C-API-Transcoding#multithreading-the-job-pool).
- Python: `Transcoder.set_job_pool_threads(n)` (native backend; the WASM backend's single threaded module has no threads). While a pool is set, the `Transcoder`'s decode/transcode methods pass `TranscodeDecodeFlags.ALLOW_JOB_POOL` themselves.

## WebAssembly (WebGL Module)

- Both the **threaded transcoder modules** and the **threaded encoder modules** (built with Emscripten pthreads) have a job pool. `webgl/transcoder/CMakeLists.txt` builds 6 transcoder variants, 4 of which are threaded (`basis_transcoder_threads`, `basis_transcoder_threads_simd`, `basis_transcoder_threads_wasm64`, and `basis_transcoder_threads_wasm64_simd`); `basis_transcoder` and `basis_transcoder_simd` are single threaded. The threaded encoder modules (`basis_encoder_threads*`) share the same pool API.
- Create the pool with `initializeBasisMT(n)` (or `initializeBasis()` then `setGlobalJobPoolThreads(n)`), where `n` = extra worker threads (0 = no pool), clamped to `BASISU_WASM_PTHREAD_POOL_SIZE` (32 in the default build). `initializeBasis()` alone creates no pool. In the threaded encoder modules, the same pool is also used by threaded encodes (`controlThreading(true)`).
- Opt in per transcode: `KTX2File.transcodeImageWithFlags(..., flags | cDecodeFlagsAllowJobPool)`. Without a pool it prints an error and transcodes single threaded.
- `setGlobalJobPoolThreads()` is refused while the pool is in use.
- The threaded modules need a cross-origin isolated page (COOP/COEP headers, for `SharedArrayBuffer`), and are built for the browser (`ENVIRONMENT=web,worker`), not Node.

## Command Line Tool

`basisu -unpack` and `-validate` opt in when they run with more than 1 thread (`-no_multithreading` disables it, `-max_threads N` limits it). `-verify_threaded_transcoding` (with `-unpack`/`-validate`, `.ktx2` files) transcodes every image both multithreaded and single threaded and checks the outputs are identical.
