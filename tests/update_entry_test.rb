require 'minitest/autorun'
require 'tmpdir'
require 'fileutils'

class UpdateEntryTest < Minitest::Test
  SOURCE = File.expand_path('../extensions/tubes/studiox4_tubes/update_entry.rb', __dir__)

  def setup
    @prior = {}
    %i[StudioX4 UI Sketchup].each do |key|
      @prior[key] = Object.send(:remove_const, key) if Object.const_defined?(key, false)
    end
    Object.const_set(:StudioX4, Module.new)
    Object.const_set(:UI, Module.new)
    Object.const_set(:Sketchup, Module.new)
    @items = []
    @timers = []
    @tools = []
    @requires = []
    menu = Object.new
    items, timers, tools, requires = @items, @timers, @tools, @requires
    menu.define_singleton_method(:add_item) { |name, &block| items << [name,block]; items.length }
    StudioX4.define_singleton_method(:menu) { menu }
    StudioX4.define_singleton_method(:tools) { tools }
    UI.define_singleton_method(:start_timer) { |_,_,&block| timers << block }
    Sketchup.define_singleton_method(:require) { |path| requires << path }
  end

  def teardown
    %i[StudioX4 UI Sketchup].each { |const| Object.send(:remove_const, const) }
    @prior.each { |key,value| Object.const_set(key,value) }
  end

  def test_one_deferred_command_and_newest_provider_wins_for_any_load_order
    load SOURCE
    first = []
    StudioX4.register_modeling_update_provider(3) { first << :new }
    3.times { load SOURCE }
    assert_empty @requires
    assert_equal 1, @timers.size
    @timers.each(&:call)
    assert_equal ['檢查外掛更新…'], @items.map(&:first)
    @items.first.last.call
    assert_equal [:new], first
  end

  def test_mixed_versions_only_list_running_tools
    load SOURCE
    {FaceTiles: ['X4面磁磚分割系統','1.10.1'], Tubes: ['X4線轉管系統','1.3.0']}.each do |id,(title,ver)|
      mod = StudioX4.const_set(id, Module.new)
      mod.const_set(:TOOLNAME,title)
      mod.const_set(:VERSION,ver)
      @tools << [title,ver]
    end
    StudioX4.const_set(:Louvres,Module.new)
    @tools << ['別的外掛','9.0.0']
    assert_equal({'face_tiles'=>'1.10.1','tubes'=>'1.3.0'}, StudioX4.modeling_update_versions)
  end

  Extension = Struct.new(:name, :version, :extension_path, :loaded?, :load_on_start?)

  def with_inventory(entries)
    Dir.mktmpdir do |plugins|
      Sketchup.define_singleton_method(:extensions) { entries }
      Sketchup.define_singleton_method(:find_support_file) { |_| plugins }
      yield plugins
    end
  end

  def test_only_one_installed_and_disabled_is_not_missing
    load SOURCE
    @tools << ['X4線轉管系統', '1.3.0']
    mod = StudioX4.const_set(:Tubes, Module.new)
    mod.const_set(:TOOLNAME,'X4線轉管系統')
    mod.const_set(:VERSION,'1.3.0')
    installed = [
      Extension.new('X4線轉管系統','1.3.0', 'C:\\Plugins\\studiox4_tubes.rb',true,true),
      Extension.new('X4格柵/百葉系統','2.3.0', 'C:\\Plugins\\studiox4_louvres.rb',false,false)
    ]
    with_inventory(installed) do |plugins|
      FileUtils.mkdir_p(File.join(plugins,'studiox4_face_tiles'))
      File.write(File.join(plugins,'studiox4_face_tiles','main.rb'),'')
      state = StudioX4.modeling_update_inventory
      assert_equal({presence:'loaded',version:'1.3.0'}, state.fetch('tubes'))
      assert_equal({presence:'disabled',version:'2.3.0'}, state.fetch('louvres'))
      assert_equal 'unloaded', state.fetch('face_tiles')[:presence]
      assert_equal({presence:'missing',version:nil}, state.fetch('fillet'))
    end
  end

  def test_empty_folder_without_extension_code_can_be_installed
    load SOURCE
    with_inventory([]) do |plugins|
      Dir.mkdir(File.join(plugins,'studiox4_fillet'))
      assert_equal 'missing', StudioX4.modeling_update_inventory.fetch('fillet')[:presence]
    end
  end

  def test_registry_or_filesystem_failure_does_not_offer_clean_install
    load SOURCE
    with_inventory([]) do |plugins|
      Sketchup.define_singleton_method(:find_support_file) { |_| File.join(plugins, 'unavailable') }
      assert StudioX4.modeling_update_inventory.values.all? { |x| x[:presence] == 'unknown' }
      Sketchup.define_singleton_method(:find_support_file) { |_| plugins }
      Sketchup.define_singleton_method(:extensions) { raise 'unavailable' }
      assert StudioX4.modeling_update_inventory.values.all? { |x| x[:presence] == 'unknown' }
    end
  end

  def test_unregistered_root_and_registry_only_entry_are_present
    load SOURCE
    with_inventory([Extension.new('X4圓角倒角系統','2.4.0',nil,false,true)]) do |plugins|
      File.write(File.join(plugins,'studiox4_tubes.rb'),'')
      state=StudioX4.modeling_update_inventory
      assert_equal({presence:'unloaded',version:'2.4.0'},state.fetch('fillet'))
      assert_equal({presence:'unloaded',version:nil},state.fetch('tubes'))
      assert_equal 'missing',state.fetch('louvres')[:presence]
    end
  end

  def test_busy_scopes_release_even_on_error_and_keep_independent_tool_sessions
    load SOURCE
    token = Object.new
    refute StudioX4.modeling_update_busy?
    assert_raises(RuntimeError) do
      StudioX4.with_modeling_command do
        StudioX4.with_modeling_command { assert StudioX4.modeling_update_busy? }
        StudioX4.modeling_tool_active(token,true)
        raise 'interrupted'
      end
    end
    assert StudioX4.modeling_update_busy?
    2.times { StudioX4.modeling_tool_active(token,false) }
    refute StudioX4.modeling_update_busy?
  end
end
