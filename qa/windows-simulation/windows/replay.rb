# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'optparse'
require 'rbconfig'
require 'tmpdir'

module X4PackageReplay
  extend self

  def manifest
    reference = JSON.parse(File.read(File.join(__dir__, 'packages.json'), encoding: 'UTF-8'))
    raise 'Unsupported package manifest' unless reference['schema'] == 1

    reference
  end

  def sha(path)
    Digest::SHA256.file(path).hexdigest
  end

  def verified_inputs(entries, source, previous:)
    archives = Dir.glob(File.join(source, '*.rbz')).sort
    by_sha = previous ? archives.to_h { |path| [sha(path), path] } : {}
    entries.transform_values do |info|
      expected = info.fetch('sha256')
      path = if previous
               by_sha[expected]
             else
               File.join(source, info.fetch('archive'))
             end
      unless path && File.file?(path) && sha(path) == expected
        raise "Missing RBZ or SHA-256 mismatch for #{info.fetch('archive')}"
      end

      [info, path]
    end
  end

  def stage_archives(checked, directory)
    FileUtils.mkdir_p(directory)
    checked.transform_values do |info, source|
      destination = File.join(directory, info.fetch('archive'))
      FileUtils.cp(source, destination)
      info.merge('archive' => destination)
    end
  end

  def run_case(config, *args)
    probe = File.join(__dir__, 'windows_probe.rb')
    command = [RbConfig.ruby, '-EUTF-8:UTF-8', '-I', __dir__, probe, '-', '-', *args]
    out, err, status = Open3.capture3(*command, stdin_data: JSON.generate(config), binmode: true)
    begin
      result = JSON.parse(out.force_encoding(Encoding::UTF_8))
    rescue JSON::ParserError
      message = err.force_encoding(Encoding::UTF_8).scrub.lines.last(5).join(' ').strip
      raise "Windows worker #{args.join(' ')} produced no JSON (status #{status.exitstatus}): #{message}"
    end
    result['worker_exit_status'] = status.exitstatus
    result['ok'] = status.success? && result['ok']
    result
  end

  # Remove session-specific temp paths from the shareable report. The worker
  # checks the real Windows paths and their byte hashes before this step.
  def public_paths(value, root)
    case value
    when Hash
      value.transform_values { |item| public_paths(item, root) }
    when Array
      value.map { |item| public_paths(item, root) }
    when String
      value.gsub(root, '<TEMP>')
    else
      value
    end
  end

  def run(options, result)
    raise 'Start the kit from a path containing only ASCII characters.' unless __dir__.ascii_only?
    raise 'Run using Windows x64 Ruby.' unless RUBY_PLATFORM.match?(/\Ax64-(mingw|mswin)/)

    expected = manifest
    current = verified_inputs(expected.fetch('official'), options.fetch(:assets), previous: false)
    old = options[:previous] ? verified_inputs(expected.fetch('previous'), options[:previous], previous: true) : nil
    result['upgrade_requested'] = !old.nil?
    Dir.mktmpdir('X4 Package QA ') do |temp|
      root = File.expand_path(temp)
      work = File.join(root, 'StudioX4 模擬 測試')
      settings = {
        'official' => stage_archives(current, File.join(work, '正式 安裝包')),
        'previous' => old ? stage_archives(old, File.join(work, '前版 安裝包')) : {},
        'fresh' => File.join(work, '全新 安裝', 'Plugins'),
        'update' => File.join(work, '舊版 升級', 'Plugins')
      }
      stages = []
      if old
        stages << ['previous-install', 'previous']
        stages << ['previous-load', 'load', 'previous', 'update', 'normal']
      end
      stages << ['install-and-reinstall', 'final']
      stages << ['normal-load', 'load', 'official', 'fresh', 'normal']
      stages << ['reverse-load', 'load', 'official', old ? 'update' : 'fresh', 'reverse']
      stages << ['delayed-load', 'load', 'official', 'fresh', 'late']
      stages << ['pure-ruby', 'logic', old ? 'update' : 'fresh']
      stages.each do |label, *args|
        step = run_case(settings, *args)
        result['steps'][label] = public_paths(step, root)
        raise "Stage #{label} failed. See the JSON result." unless step['ok']
      end
    end
    result['ok'] = true
  end
end

opts = { assets: File.expand_path('../assets', __dir__), output: File.expand_path('windows-replay.json') }
parser = OptionParser.new do |p|
  p.banner = 'Usage: ruby replay.rb [--assets DIR] [--previous DIR] [--output FILE.json]'
  p.on('--assets DIR', 'Directory with the four current RBZ files') { |dir| opts[:assets] = File.expand_path(dir) }
  p.on('--previous DIR', 'Optional directory holding all four exact prior RBZ files') { |dir| opts[:previous] = File.expand_path(dir) }
  p.on('--output FILE', 'JSON report path') { |path| opts[:output] = File.expand_path(path) }
  p.on('-h', '--help', 'Show this help') { puts p; exit }
end
begin
  parser.parse!
  raise OptionParser::InvalidArgument, "Unexpected arguments #{ARGV.inspect}" unless ARGV.empty?
  path = opts.fetch(:output)
  if File.extname(path).downcase != '.json' || path.casecmp?(File.join(__dir__, 'packages.json'))
    raise OptionParser::InvalidArgument, 'Report must be a separate .json file'
  end
rescue OptionParser::ParseError => error
  warn error.message
  exit 2
end

result = { 'ok' => false, 'scope' => 'Windows x64 Ruby package replay, SketchUp registration/menu substitute, no native SketchUp geometry',
           'steps' => {} }
begin
  X4PackageReplay.run(opts, result)
rescue StandardError, ScriptError => error
  result['error'] = error.message
  warn error.message
end
File.binwrite(opts.fetch(:output), JSON.pretty_generate(result) + "\n")
puts(result['ok'] ? 'Windows x64 package replay passed.' : 'Windows x64 package replay failed.')
exit(result['ok'] ? 0 : 1)
