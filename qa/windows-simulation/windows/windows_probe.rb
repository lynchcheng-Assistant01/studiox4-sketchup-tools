# frozen_string_literal: true
require 'json'
require 'rbconfig'
require 'fiddle'
require_relative 'archive'

module X4WindowsQA
  extend self

  def get_windows_attr(path)
    library = Fiddle.dlopen('kernel32.dll')
    function = Fiddle::Function.new(library['GetFileAttributesW'], [Fiddle::TYPE_VOIDP], Fiddle::TYPE_LONG)
    name = path.tr('/', '\\').encode(Encoding::UTF_16LE).b + "\0\0".b
    function.call(Fiddle::Pointer[name])
  end

  def runtime
    raise 'Expected an x64 Windows Ruby interpreter' unless RUBY_PLATFORM.match?(/\Ax64-(mingw|mswin)/) && Fiddle::SIZEOF_VOIDP == 8

    win = begin
      library = Fiddle.dlopen('ntdll.dll')
      function = Fiddle::Function.new(library['wine_get_version'], [], Fiddle::TYPE_VOIDP)
      Fiddle::Pointer.new(function.call).to_s
    rescue Fiddle::DLError
      nil
    end
    { ruby: RUBY_DESCRIPTION, ruby_version: RUBY_VERSION, platform: RUBY_PLATFORM,
      host_os: RbConfig::CONFIG.fetch('host_os'), pointer_bytes: Fiddle::SIZEOF_VOIDP,
      runtime: win ? 'Wine' : 'Windows', wine_version_from_ntdll: win, zlib: Zlib.zlib_version }
  end

  def inspect_path(path)
    attributes = get_windows_attr(path)
    raise "Win32 Unicode path failed: #{path}" if attributes == -1 || (attributes & 16).zero?

    [path, attributes]
  end

  def tree(root)
    Dir.glob(File.join(root, '**', '*')).select { |p| File.file?(p) }.to_h do |path|
      [path.delete_prefix(root + '/'), Digest::SHA256.file(path).hexdigest]
    end
  end

  def previous(config)
    do_install(config, 'previous', 'update')
  end

  def final_install(config)
    first = do_install(config, 'official', 'fresh')
    second = do_install(config, 'official', 'fresh')
    raise 'An identical reinstall altered the installed files' unless first[:installed_files] == second[:installed_files]

    evidence = { fresh: first, reinstall: second }
    return evidence if config.fetch('previous', {}).empty?

    expected_old = config.fetch('previous').values.map { |p| p.fetch('files') }.reduce({}, :merge)
    raise 'Upgrade path did not begin with the expected previous release' unless tree(config.fetch('update')) == expected_old
    upgrade = do_install(config, 'official', 'update')
    expected_new = first[:installed_files]
    raise 'Upgrade differs from clean install' unless expected_new == upgrade[:installed_files]

    added = expected_new.keys - expected_old.keys
    raise 'Tube request.rb missing from old-to-new upgrade evidence' unless added.include?('studiox4_tubes/request.rb')
    raise 'Louvre section_mesh.rb missing from old-to-new upgrade evidence' unless added.include?('studiox4_louvres/section_mesh.rb')
    evidence.merge(update: upgrade, new_paths: added.sort,
                   changed_paths: (expected_new.keys & expected_old.keys).select { |path| expected_new[path] != expected_old[path] }.sort)
  end

  def do_install(config, product_set, target)
    destination = config.fetch(target)
    FileUtils.mkdir_p(destination)
    expected = config.fetch(product_set)
    product_data = expected.transform_values { |product| WindowsRBZ.extract(product, destination) }
    exact = expected.values.map { |product| product.fetch('files') }.reduce({}, :merge)
    actual = tree(destination)
    raise 'Installed files differ from the complete archive inventory' unless actual == exact

    { location: inspect_path(destination), products: product_data, installed_files: actual }
  end

  def app_loader(config, product_set, root_key, order)
    require_relative 'api_stub'
    plugin_root = config.fetch(root_key)
    expected = config.fetch(product_set)
    roots = expected.keys.sort
    roots.reverse! if order == 'reverse'
    loaded = []
    about_counts = []

    roots.each_with_index do |key, i|
      if order == 'late' && i == roots.length - 1
        WindowsAPIProbe.flush_timers
        about_counts << StudioX4.tools.length
      end
      path = File.join(plugin_root, expected.fetch(key).fetch('root'))
      load path
      load path
      loaded << path
    end
    WindowsAPIProbe.flush_timers

    registrations = WindowsAPIProbe.registered.map do |extension, enabled|
      { name: extension.name, version: extension.version, entry: extension.entry, enabled: enabled }
    end
    unless registrations.length == 4 && registrations.map { |ext| ext[:name] }.sort == expected.values.map { |p| p.fetch('tool') }.sort
      raise "Unexpected root registrations #{registrations.inspect}"
    end
    expected.each_value do |p|
      actual = registrations.find { |ext| ext[:name] == p.fetch('tool') }
      unless actual[:version] == p.fetch('version') && actual[:enabled] && actual[:entry].include?('StudioX4 模擬 測試')
        raise "Wrong version, enabled state, or entry location for #{p.fetch('tool')}"
      end
      mod = StudioX4.const_get(p.fetch('module'), false)
      raise 'Loaded module version differs' unless mod::VERSION == p.fetch('version')
    end

    parent = WindowsAPIProbe.menus.fetch('Extensions')
    raise 'Multiple StudioX4 submenus' unless parent.submenus.map(&:name) == ['StudioX4']
    menu = parent.submenus.first
    labels = menu.items.map(&:first).compact
    expected_labels = expected.values.map { |p| p.fetch('menu') } + ['關於 StudioX4…']
    raise "Wrong menu count or commands #{labels.inspect}" unless labels.sort == expected_labels.sort
    if order == 'late'
      raise 'Missing three-extension stage' unless about_counts == [3]
      raise 'Missing fourth About registration' unless StudioX4.tools.length == 4
    else
      raise 'About should be installed last on cold startup' unless labels.last == '關於 StudioX4…'
    end
    menu.items.find { |label, _| label == '關於 StudioX4…' }.last.call
    about = WindowsAPIProbe.messages.last
    expected.each_value do |p|
      unless about.include?(p.fetch('tool')) && about.include?("v#{p.fetch('version')}")
        raise 'About did not reflect the actual late registration or version'
      end
    end

    { product_set: product_set, order: order, loaded_roots: loaded, registrations: registrations,
      submenu: parent.submenus.first.name, menus: labels, about: about, about_counts_before_late_load: about_counts,
      extension_require_paths: WindowsAPIProbe.requires, sketchup_api: 'registration/menu substitute with no Geom' }
  end
end

config_path, output_path, mode, *rest = ARGV
begin
  input = config_path == '-' ? $stdin.binmode.read : File.binread(config_path)
  config = JSON.parse(input.force_encoding(Encoding::UTF_8))
  runtime = X4WindowsQA.runtime
  data = case mode
         when 'previous' then X4WindowsQA.previous(config)
         when 'final' then X4WindowsQA.final_install(config)
         when 'load' then X4WindowsQA.app_loader(config, *rest)
         when 'logic'
           load_record = X4WindowsQA.app_loader(config, 'official', rest.first || 'fresh', 'normal')
           require_relative 'logic_checks'
           { loader: load_record, cases: WindowsLogic.run }
         else raise "Unexpected stage #{mode}"
         end
  ok = mode != 'logic' || data.fetch(:cases).all? { |result| result.fetch(:ok) }
  result = { ok: ok, mode: mode, runtime: runtime, data: data }
rescue StandardError, ScriptError => error
  result = { ok: false, mode: mode, error: error.message, class: error.class.name, backtrace: error.backtrace.first(8) }
end
if output_path == '-'
  $stdout.binmode.write(JSON.pretty_generate(result))
else
  File.binwrite(output_path, JSON.pretty_generate(result))
end
exit(result.fetch(:ok) ? 0 : 1)
