# 相同的空白模型與分段數可比較兩版，時間單位為毫秒。
module X4FilletBenchmark
  def self.run(model, segments: 24, repeats: 5)
    X4FilletReleaseTests.assert_scratch(model)
    fillet = StudioX4::Fillet
    solid = fillet::Solid
    opts = { kind: :fillet, size: 90, segs: segments }
    settings = fillet.sanitize(opts)
    expected = 6 + 12 * segments + 8 * segments**2
    build_ms = []
    apply_ms = []
    volumes = []
    mark = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
    (repeats + 1).times do |sample|
      faces = X4FilletReleaseTests.solid_box(model.entities)
      edges = X4FilletReleaseTests.edges_of(faces)
      started = mark.call
      geometry = solid.build(faces, edges, settings)
      elapsed = (mark.call - started) * 1_000
      X4FilletReleaseTests.verify(geometry[:ok] && geometry[:nfaces] == expected,
                                  "幾何產生錯誤：#{geometry[:msg]}")
      build_ms << elapsed unless sample.zero?
      started = mark.call
      result = solid.apply(faces, edges, opts, true)
      elapsed = (mark.call - started) * 1_000
      X4FilletReleaseTests.verify(result[:ok], "套用失敗：#{result[:msg]}")
      X4FilletReleaseTests.assert_solid(result[:group], expected)
      unless sample.zero?
        apply_ms << elapsed
        volumes << result[:group].volume / 1.mm**3
      end
      result[:group].erase!
    end
    { version: fillet::VERSION, sketchup: Sketchup.version, ruby: RUBY_VERSION,
      segments: segments, expected_faces: expected, samples: repeats,
      build_ms: build_ms.map { |ms| ms.round(2) }, apply_ms: apply_ms.map { |ms| ms.round(2) },
      median_build_ms: build_ms.sort[repeats / 2].round(2), median_apply_ms: apply_ms.sort[repeats / 2].round(2),
      volume_mm3: volumes.map { |volume| volume.round(2) }.uniq }
  end
end
