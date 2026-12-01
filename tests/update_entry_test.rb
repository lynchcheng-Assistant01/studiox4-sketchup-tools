require 'minitest/autorun'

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
    StudioX4.register_modeling_update_provider(2) { first << :new }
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
