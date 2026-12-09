require 'minitest/autorun'
require 'minitest/mock'
require 'tmpdir'
require 'fileutils'

class UpdateEntryTest < Minitest::Test
  SOURCE = File.expand_path('../extensions/tubes/studiox4_tubes/update_entry.rb', __dir__)
  SERVICE_SOURCE = File.join(File.dirname(SOURCE), 'update_service.rb')
  SHARED_SOURCE = File.join(File.dirname(SOURCE), 'studiox4_shared.rb')
  HOST_CONSTANTS = %i[StudioX4 UI Sketchup MB_OK TB_VISIBLE TB_HIDDEN TB_NEVER_SHOWN].freeze
  CONSOLE_LABEL = '主控台 Console'.freeze
  CATALOG_EXTENSIONS = {
    'renderer' => %w[studiox4_openai_render 3.9] + ['StudioX4 OpenAI Render'],
    'face_tiles' => %w[studiox4_face_tiles 1.12.0] + ['X4面磁磚分割系統'],
    'fillet' => %w[studiox4_fillet 2.5.0] + ['X4圓角倒角系統'],
    'louvres' => %w[studiox4_louvres 2.4.0] + ['X4格柵/百葉系統'],
    'tubes' => %w[studiox4_tubes 1.4.0] + ['X4線轉管系統'],
    'shell' => %w[x4_shell 1.0.1] + ['X4 Shell'],
    'slicer' => %w[x4_slicer 1.0.1] + ['X4 Slicer'],
    'bezier_line' => %w[x4_bezier_line 1.0.1] + ['X4 Bezier Line'],
    'material_replacer' => %w[x4_material_replacer 1.0.1] + ['X4 Material Replacer'],
    'solid_inspector' => %w[x4_solid_inspector 1.0.1] + ['X4 Solid Inspector']
  }.freeze

  class Command
    attr_accessor :small_icon, :large_icon, :tooltip, :status_bar_text, :menu_text

    def initialize(name, &handler)
      @menu_text = name
      @handler = handler
    end

    def call
      @handler.call
    end
  end

  class Toolbar
    attr_reader :name, :items, :visible

    def initialize(name, history)
      @name = name
      @history = history
      @items = []
      @visible = false
    end

    def get_last_state
      @history
    end

    def add_item(command)
      @items << command
    end

    def show
      @visible = true
    end

    def restore
      @visible = get_last_state == TB_VISIBLE
    end
  end

  class Menu
    attr_reader :items, :inserted_labels

    def initialize
      @items = []
      @inserted_labels = []
    end

    def add_item(item, &handler)
      @items << [item, handler]
      @inserted_labels << (item.is_a?(Command) ? item.menu_text : item).dup
      @items.length
    end

    def add_submenu(label)
      child = Menu.new
      @items << [label, child]
      @inserted_labels << label
      child
    end

    def add_separator
      @items << [:separator, nil]
      @inserted_labels << :separator
    end

    def entry(label)
      @items.fetch(@inserted_labels.index(label))
    end

    def invoke(label)
      item, handler = entry(label)
      (handler || item).call
    end
  end

  def setup
    @prior = {}
    HOST_CONSTANTS.each do |key|
      @prior[key] = Object.send(:remove_const, key) if Object.const_defined?(key, false)
    end
    Object.const_set(:StudioX4, Module.new)
    Object.const_set(:UI, Module.new)
    Object.const_set(:Sketchup, Module.new)
    Object.const_set(:MB_OK, 0)
    Object.const_set(:TB_VISIBLE, 1)
    Object.const_set(:TB_HIDDEN, 0)
    Object.const_set(:TB_NEVER_SHOWN, -1)
    @menu = Menu.new
    @items = @menu.items
    @timers = []
    @toolbars = []
    @submenus = []
    @toolbar_history = TB_NEVER_SHOWN
    @errors = []
    @tools = []
    @requires = []
    menu, timers, requires = @menu, @timers, @requires
    extensions_menu = Object.new
    submenus = @submenus
    extensions_menu.define_singleton_method(:add_submenu) { |name| submenus << name; menu }
    UI.define_singleton_method(:menu) do |name|
      raise name unless name == 'Extensions'

      extensions_menu
    end
    UI.define_singleton_method(:start_timer) { |_, _, &block| timers << block }
    errors = @errors
    UI.define_singleton_method(:messagebox) { |message, *| errors << message }
    UI.const_set(:Command, Command)
    toolbars = @toolbars
    history = -> { @toolbar_history }
    UI.const_set(:Toolbar, Class.new)
    UI::Toolbar.define_singleton_method(:new) do |name|
      Toolbar.new(name, history.call).tap { |toolbar| toolbars << toolbar }
    end
    Sketchup.define_singleton_method(:require) { |path| requires << path }
    Sketchup.define_singleton_method(:version) { '27.0.300' }
    Sketchup.define_singleton_method(:platform) { :platform_osx }
  end

  def teardown
    HOST_CONSTANTS.each { |const| Object.send(:remove_const, const) }
    @prior.each { |key, value| Object.const_set(key, value) }
  end

  def install_legacy_provider
    # V2 keeps the original menu closure and reads the selected presenter on click.
    StudioX4.module_eval do
      def self.menu
        @menu ||= UI.menu('Extensions').add_submenu('StudioX4')
      end unless respond_to?(:menu)

      def self.register_modeling_update_provider(revision, &open_panel)
        if !@modeling_update_revision || revision > @modeling_update_revision
          @modeling_update_revision = revision
          @open_modeling_update_panel = open_panel
        end
        return if @modeling_update_menu_scheduled

        @modeling_update_menu_scheduled = true
        UI.start_timer(0, false) do
          @modeling_update_menu_item ||= menu.add_item('檢查外掛更新…') { @open_modeling_update_panel.call }
        end
      end unless respond_to?(:register_modeling_update_provider)
    end
    StudioX4.register_modeling_update_provider(2) { raise 'V2 presenter was selected' }
  end

  def stub_catalog_panel(namespace = :ExtensionConsole)
    catalog = StudioX4.const_set(namespace, Module.new)
    panel = Module.new
    panel.define_singleton_method(:show) { :catalog_open }
    panel.define_singleton_method(:dialog) { nil }
    catalog.const_set(:Panel, panel)
  end

  def install_published_plugins(revision, &presenter)
    # The official V4 and Warehouse V5 entries share these startup flags. Their
    # timer copies the Plugins label into the native menu at insertion time.
    StudioX4.module_eval do
      def self.menu
        @menu ||= UI.menu('Extensions').add_submenu('StudioX4')
      end unless respond_to?(:menu)

      def self.register_modeling_update_provider(revision, &open_panel)
        return if @modeling_update_revision && revision <= @modeling_update_revision

        @modeling_update_revision = revision
        @open_modeling_update_panel = open_panel
      end unless respond_to?(:register_modeling_update_provider)

      def self.open_extension_catalog
        @open_modeling_update_panel.call
      end unless respond_to?(:open_extension_catalog)

      def self.register_catalog_busy(id, &busy)
        (@catalog_busy_checks ||= {})[id] = busy
      end unless respond_to?(:register_catalog_busy)
    end
    StudioX4.module_exec(revision, presenter) do |version, open_panel|
      if version == 5
        @warehouse_plugin_provider = true
        register_catalog_busy('warehouse_distribution') { true }
        register_modeling_update_provider(version, &open_panel)
      end
      next if @plugins_catalog_scheduled

      register_modeling_update_provider(version, &open_panel) if version == 4
      @modeling_update_menu_item = :plugins_pending
      @modeling_update_menu_scheduled = true
      @extension_catalog_scheduled = true
      @plugins_catalog_scheduled = true
      UI.start_timer(0, false) do
        @plugins_command = UI::Command.new('Plugins') { open_extension_catalog }
        @plugins_command.menu_text = 'Plugins'
        @modeling_update_menu_item = menu.add_item(@plugins_command)
        @extension_catalog_toolbar = UI::Toolbar.new('StudioX4 外掛目錄')
        @extension_catalog_toolbar.add_item(@plugins_command)
      end
    end
  end

  def install_v3_provider
    StudioX4.module_eval do
      def self.register_modeling_update_provider(revision, &open_panel)
        return if @modeling_update_revision && revision <= @modeling_update_revision

        @modeling_update_revision = revision
        @open_modeling_update_panel = open_panel
      end unless respond_to?(:register_modeling_update_provider)

      def self.register_extension_catalog
        return if @extension_catalog_scheduled

        register_modeling_update_provider(3) { raise 'V3 presenter was selected' }
        @extension_catalog_scheduled = true
        UI.start_timer(0, false) do
          command = @extension_catalog_command = UI::Command.new('檢查外掛更新…') { open_extension_catalog }
          @modeling_update_menu_item ||= menu.add_item(command)
          @extension_catalog_toolbar = UI::Toolbar.new('StudioX4 外掛目錄')
          @extension_catalog_toolbar.add_item(command)
        end
      end
    end
    StudioX4.register_extension_catalog
  end

  def drain_timers
    @timers.shift.call until @timers.empty?
  end

  def test_renderer_or_new_tool_can_boot_without_the_shared_runtime
    load SOURCE
    load SOURCE
    assert_empty @requires
    assert_equal 1, @timers.size
    refute StudioX4.respond_to?(:tools)
    refute StudioX4.catalog_install_locked?('renderer')
    drain_timers
    assert_equal ['StudioX4'], @submenus
    assert_equal 1, @items.size
    assert_equal 1, @toolbars.size
    assert_equal 'StudioX4 外掛目錄', @toolbars.first.name
    assert @toolbars.first.visible
    command = @items.first.first
    assert_same command, @toolbars.first.items.first
    assert_equal CONSOLE_LABEL, command.menu_text
    assert File.file?(command.small_icon)
    assert File.file?(command.large_icon)

    stub_catalog_panel
    assert_equal :catalog_open, command.call
    assert_equal :catalog_open, StudioX4.open_extension_catalog
    assert_equal %w[update_service update_panel update_service update_panel], @requires.map { |path| File.basename(path) }
    assert_empty @errors
  end

  def test_old_entry_already_visible_can_open_the_plugins_page
    install_legacy_provider
    drain_timers
    original_item = @items.first
    load SOURCE
    load SOURCE
    drain_timers
    assert_equal 2, @items.size
    assert_same original_item, @items.first
    assert_equal CONSOLE_LABEL, @items.last.first.menu_text
    assert_equal 1, @toolbars.size
    assert_equal ['StudioX4'], @submenus
    stub_catalog_panel
    assert_equal :catalog_open, @items.first.last.call
    assert_equal :catalog_open, @items.last.first.call
  end

  def test_v2_starting_before_plugins_does_not_add_its_deferred_menu
    install_legacy_provider
    load SOURCE
    drain_timers
    assert_equal [CONSOLE_LABEL], @menu.inserted_labels
    assert_equal 1, @toolbars.size
    stub_catalog_panel
    assert_equal :catalog_open, @items.first.first.call
  end

  def test_v2_loaded_after_plugins_does_not_replace_the_command
    @toolbar_history = TB_HIDDEN
    load SOURCE
    install_legacy_provider
    drain_timers
    assert_equal 1, @items.size
    assert_equal 1, @toolbars.size
    refute @toolbars.first.visible
    command = @items.first.first
    assert_same command, @toolbars.first.items.first
    stub_catalog_panel
    assert_equal :catalog_open, command.call
  end

  def assert_one_plugins_menu_and_toolbar
    drain_timers
    assert_equal [CONSOLE_LABEL], @menu.inserted_labels
    assert_equal 1, @toolbars.size
    assert_same @items.first.first, @toolbars.first.items.first
    stub_catalog_panel
    assert_equal :catalog_open, @items.first.first.call
  end

  def test_v3_starting_before_plugins_shares_one_menu_and_toolbar
    install_v3_provider
    10.times { load SOURCE }
    assert_one_plugins_menu_and_toolbar
  end

  def test_v3_starting_after_plugins_shares_one_menu_and_toolbar
    load SOURCE
    install_v3_provider
    9.times { load SOURCE }
    assert_one_plugins_menu_and_toolbar
  end

  def test_reuses_a_live_v3_toolbar_without_renaming_its_existing_menu_item
    install_v3_provider
    StudioX4.define_singleton_method(:menu) { UI.menu('Extensions').add_submenu('StudioX4') }
    drain_timers
    first = @items.first.first
    load SOURCE
    drain_timers
    assert_equal ['檢查外掛更新…', CONSOLE_LABEL], @menu.inserted_labels
    assert_equal 1, @toolbars.size
    assert_same first, @toolbars.first.items.first
    stub_catalog_panel
    assert_equal :catalog_open, first.call
    assert_equal :catalog_open, @items.last.first.call
  end

  def test_registry_keeps_each_products_labels_and_native_proc
    load SOURCE
    results = []
    action = -> { results << 'renderer' }
    assert_same action, StudioX4.register_plugin_action('renderer', 'render', '開啟 Renderer', &action)
    assert_same action, StudioX4.plugin_action('renderer', 'render')
    assert_nil StudioX4.plugin_action('slicer', 'render')
    assert_nil StudioX4.register_plugin_action('unknown', 'render', 'label', &action)
    assert_nil StudioX4.register_plugin_action('renderer', '../open', 'label', &action)
    assert_nil StudioX4.register_plugin_action('renderer', 'nothing', 'label')
    assert_equal [['render', '開啟 Renderer']], StudioX4.plugin_actions_for('renderer')
    assert_empty StudioX4.plugin_actions_for('unknown')
    StudioX4.plugin_action('renderer', 'render').call
    assert_equal ['renderer'], results
    assert_empty @requires
  end

  def test_every_catalog_product_can_register_a_launch_action
    load SOURCE
    CATALOG_EXTENSIONS.each do |id, (_loader, _version, name)|
      action = -> { id }
      assert_same action, StudioX4.register_plugin_action(id, 'open', name, &action)
      assert_equal id, StudioX4.plugin_action(id, 'open').call
    end
  end

  def test_v4_first_inserts_the_console_label_into_the_shared_native_menu
    install_published_plugins(4) { :v4_open }
    load SOURCE
    stub_catalog_panel
    assert_empty @requires

    assert_one_official_console
    assert_equal :catalog_open, @menu.invoke(CONSOLE_LABEL)
    assert_equal %w[update_service update_panel].map { |file| File.join(File.dirname(SOURCE), file) }, @requires
  end

  def test_console_first_reserves_the_native_menu_for_a_later_v4_tool
    load SOURCE
    install_published_plugins(4) { :v4_open }
    stub_catalog_panel

    assert_one_official_console
    assert_equal :catalog_open, @menu.invoke(CONSOLE_LABEL)
    assert_equal :catalog_open, StudioX4.open_extension_catalog
  end

  def test_existing_v4_toolbar_also_opens_the_new_console
    install_published_plugins(4) { :v4_open }
    drain_timers
    command = @toolbars.first.items.first
    assert_equal :v4_open, command.call

    load SOURCE
    stub_catalog_panel
    drain_timers

    assert_equal 1, @items.length
    assert_same command, @toolbars.first.items.first
    assert_equal CONSOLE_LABEL, command.menu_text
    assert_equal :catalog_open, command.call
  end

  def test_warehouse_first_owns_launch_after_console_loads
    install_published_plugins(5) { :warehouse_open }
    load SOURCE
    stub_catalog_panel

    assert_one_official_console
    assert_equal :warehouse_open, @menu.invoke(CONSOLE_LABEL)
    assert StudioX4.warehouse_plugins_catalog?
    assert StudioX4.catalog_busy?
    assert_empty @requires
  end

  def test_later_warehouse_disables_new_and_open_git_hub_catalogs
    load SOURCE
    panel = stub_catalog_panel
    refresh_modes = []
    panel.define_singleton_method(:refresh) { refresh_modes << StudioX4.warehouse_plugins_catalog? }
    drain_timers
    command = @toolbars.first.items.first
    assert_equal :catalog_open, command.call
    refute StudioX4.catalog_busy?

    install_published_plugins(5) { :warehouse_open }

    assert_equal [true], refresh_modes
    assert StudioX4.catalog_busy?, 'the still-open V4 installer must see the Warehouse busy guard'
    refute StudioX4.plugins_install_locked?('tubes'), 'the Warehouse mode must allow native tool launches'
    assert_one_official_console
    assert_equal :warehouse_open, command.call
  end

  def test_shared_entry_retires_open_console_before_showing_warehouse
    install_published_plugins(4) { :v4_open }
    load SOURCE
    panel = stub_catalog_panel
    dialog = Object.new
    console_visible = false
    dialog.define_singleton_method(:visible?) { console_visible }
    dialog.define_singleton_method(:close) { console_visible = false }
    panel.define_singleton_method(:dialog) { dialog }
    panel.define_singleton_method(:show) do
      console_visible = true
      dialog
    end
    drain_timers
    assert_same dialog, @menu.invoke(CONSOLE_LABEL)

    warehouse_opened_with_console_visible = []
    install_published_plugins(5) do
      warehouse_opened_with_console_visible << dialog.visible?
      :warehouse_open
    end

    assert dialog.visible?
    assert_equal :warehouse_open, @menu.invoke(CONSOLE_LABEL)
    assert_equal [false], warehouse_opened_with_console_visible
    refute dialog.visible?
  end

  def test_native_menu_groups_loaded_products_and_uses_the_toolbar_callbacks
    install_published_plugins(4) { :v4_open }
    provide_sketchup_support = !$LOADED_FEATURES.include?('sketchup.rb')
    $LOADED_FEATURES << 'sketchup.rb' if provide_sketchup_support
    load SHARED_SOURCE
    StudioX4.register_tool('X4線轉管系統', '1.4.4')
    load SOURCE

    results = []
    actions = [
      ['tubes', 'launch', '線轉管／型材…'],
      ['renderer', 'render', 'Render'],
      ['renderer', 'material_id', '材質 ID 預覽（試作）']
    ]
    toolbar = Toolbar.new('Products', TB_NEVER_SHOWN)
    actions.each do |id, action_id, label|
      action = proc do
        StudioX4.with_plugins_modeling_command(id) { results << [id, action_id] }
      end
      StudioX4.register_plugin_action(id, action_id, label, &action)
      toolbar.add_item(Command.new(label, &action))
    end
    drain_timers

    assert_equal [CONSOLE_LABEL, 'X4 Renderer', 'X4線轉管系統', :separator, '關於 StudioX4…'], @menu.inserted_labels
    _, renderer = @menu.entry('X4 Renderer')
    assert_equal ['Render', '材質 ID 預覽（試作）'], renderer.inserted_labels
    @menu.invoke('X4線轉管系統')
    renderer.invoke('材質 ID 預覽（試作）')
    toolbar.items[0].call
    toolbar.items[2].call
    assert_equal [['tubes', 'launch'], ['renderer', 'material_id']] * 2, results

    StudioX4.stub(:plugins_install_locked?, ->(id) { id == 'tubes' }) do
      @menu.invoke('X4線轉管系統')
      toolbar.items[0].call
    end
    assert_equal 4, results.length
    assert_equal 2, @errors.length
    @menu.invoke('關於 StudioX4…')
    assert_includes @errors.last, 'X4線轉管系統　v1.4.4'
  ensure
    $LOADED_FEATURES.delete('sketchup.rb') if provide_sketchup_support
  end

  def test_renderer_remains_first_in_the_catalog_when_enabled_after_startup
    load SOURCE
    StudioX4.register_plugin_action('tubes', 'launch', '線轉管') { :tubes }
    drain_timers
    assert_equal [CONSOLE_LABEL, 'X4線轉管系統'], @menu.inserted_labels

    StudioX4.register_plugin_action('renderer', 'render', 'Render') { :render }
    StudioX4.register_plugin_action('renderer', 'material_id', '材質 ID 預覽') { :material_id }
    drain_timers
    assert_equal 1, @menu.inserted_labels.count('X4 Renderer')
    assert_equal :render, @menu.entry('X4 Renderer').last.invoke('Render')

    load SERVICE_SOURCE
    service = StudioX4::ExtensionConsole::Service.new(busy: -> { false }, publish: -> {},
                                                      inventory: -> { {} })
    assert_equal 'renderer', service.state.fetch(:rows).first.fetch(:id)
  end

  def test_future_tool_can_supply_its_own_product_name_when_registering
    load SOURCE
    action = -> { :new_tool }
    registered = StudioX4.register_plugin_action('new_tool', 'launch', 'Open', product_name: 'X4 New Tool', &action)
    assert_same action, registered
    drain_timers

    assert_equal [CONSOLE_LABEL, 'X4 New Tool'], @menu.inserted_labels
    assert_equal :new_tool, @menu.invoke('X4 New Tool')
  end

  def assert_one_official_console
    drain_timers
    assert_equal [CONSOLE_LABEL], @menu.inserted_labels
    assert_equal ['StudioX4'], @submenus
    assert_equal 1, @toolbars.length
    assert_same @items.first.first, @toolbars.first.items.first
  end

  def test_console_uses_the_scalable_toolbar_icon_in_sketchup_2027
    load SOURCE
    drain_timers

    command = @toolbars.first.items.first
    icon = File.join(File.dirname(SOURCE), 'catalog.svg')
    assert_equal [icon, icon], [command.small_icon, command.large_icon]
  end

  def test_console_keeps_png_toolbar_resources_in_earlier_sketchup
    Sketchup.define_singleton_method(:version) { '26.1.257' }
    load SOURCE
    drain_timers

    command = @toolbars.first.items.first
    assert_equal %w[catalog_24.png catalog_32.png], [command.small_icon, command.large_icon].map { |icon| File.basename(icon) }
  end

  def test_catalog_uses_another_loaded_bundle_if_the_first_is_removed
    Dir.mktmpdir do |sandbox|
      first, second = %w[first second].map { |name| File.join(sandbox, name) }
      files = %w[update_entry.rb update_service.rb update_panel.rb catalog_24.png catalog_32.png]
      [first, second].each do |directory|
        FileUtils.mkdir(directory)
        FileUtils.cp(files.map { |name| File.join(File.dirname(SOURCE), name) }, directory)
        load File.join(directory, 'update_entry.rb')
      end
      drain_timers
      FileUtils.remove_entry(first)

      stub_catalog_panel
      assert_equal :catalog_open, StudioX4.open_extension_catalog
      assert_equal %w[update_service update_panel].map { |name| File.join(second, name) }, @requires
      assert_equal File.join(second, 'catalog_24.png'), @toolbars.first.items.first.small_icon
      assert_equal 1, @items.size
      assert_equal 1, @toolbars.size
    end
  end

  def test_mixed_versions_only_list_running_tools
    load SOURCE
    tools = @tools
    StudioX4.define_singleton_method(:tools) { tools }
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
    load SERVICE_SOURCE
    Dir.mktmpdir do |plugins|
      Sketchup.define_singleton_method(:extensions) { entries }
      Sketchup.define_singleton_method(:find_support_file) { |_| plugins }
      yield plugins
    end
  end

  def test_only_one_installed_and_disabled_is_not_missing
    load SOURCE
    @tools << ['X4線轉管系統', '1.3.0']
    tools = @tools
    StudioX4.define_singleton_method(:tools) { tools }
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
      state = StudioX4::ExtensionConsole::Inventory.read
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
      assert_equal 'missing', StudioX4::ExtensionConsole::Inventory.read.fetch('fillet')[:presence]
    end
  end

  def test_registry_or_filesystem_failure_does_not_offer_clean_install
    load SOURCE
    with_inventory([]) do |plugins|
      Sketchup.define_singleton_method(:find_support_file) { |_| File.join(plugins, 'unavailable') }
      assert StudioX4::ExtensionConsole::Inventory.read.values.all? { |x| x[:presence] == 'unknown' }
      Sketchup.define_singleton_method(:find_support_file) { |_| plugins }
      Sketchup.define_singleton_method(:extensions) { raise 'unavailable' }
      assert StudioX4::ExtensionConsole::Inventory.read.values.all? { |x| x[:presence] == 'unknown' }
    end
  end

  def test_unregistered_root_and_registry_only_entry_are_present
    load SOURCE
    with_inventory([Extension.new('X4圓角倒角系統','2.4.0',nil,false,true)]) do |plugins|
      File.write(File.join(plugins,'studiox4_tubes.rb'),'')
      state=StudioX4::ExtensionConsole::Inventory.read
      assert_equal({presence:'unloaded',version:'2.4.0'},state.fetch('fillet'))
      assert_equal({presence:'unloaded',version:nil},state.fetch('tubes'))
      assert_equal 'missing',state.fetch('louvres')[:presence]
    end
  end

  def test_registry_identifies_each_product_by_loader_path_or_registered_name
    load SOURCE
    [true, false].each do |use_paths|
      entries = CATALOG_EXTENSIONS.values.map do |loader, version, name|
        if use_paths
          Extension.new('New display label', version, "#{loader.upcase}.RBE", true, true)
        else
          Extension.new(name, version, nil, true, true)
        end
      end
      with_inventory(entries) do
        state = StudioX4::ExtensionConsole::Inventory.read
        assert_equal CATALOG_EXTENSIONS.keys, state.keys
        assert_equal CATALOG_EXTENSIONS.transform_values { |_loader, version, _name| { presence: 'loaded', version: version } },
                     state
      end
    end
  end

  def test_renderer_and_new_tool_states_fail_closed_when_disabled_duplicated_or_on_disk
    load SOURCE
    entries = [
      Extension.new('StudioX4 OpenAI Render', '3.9', 'studiox4_openai_render.rb', false, false),
      Extension.new('X4 Slicer', '1.0.1', 'x4_slicer.rb', true, true),
      Extension.new('X4 Slicer', '1.0.0', nil, false, true)
    ]
    with_inventory(entries) do |plugins|
      File.write(File.join(plugins, 'X4_SHELL.RBS'), '')
      FileUtils.mkdir_p(File.join(plugins, 'x4_bezier_line'))
      File.write(File.join(plugins, 'x4_bezier_line', 'main.rb'), '')
      state = StudioX4::ExtensionConsole::Inventory.read
      assert_equal({ presence: 'disabled', version: '3.9' }, state.fetch('renderer'))
      assert_equal({ presence: 'unknown', version: nil }, state.fetch('slicer'))
      assert_equal({ presence: 'unloaded', version: nil }, state.fetch('shell'))
      assert_equal({ presence: 'unloaded', version: nil }, state.fetch('bezier_line'))
      assert_equal({ presence: 'missing', version: nil }, state.fetch('solid_inspector'))
    end
  end

  def test_legacy_renderer_uses_existing_busy_probe_and_install_state_until_v3_registers
    install_legacy_provider
    load SOURCE
    renderer = StudioX4.const_set(:OpenAIRender, Module.new)
    refute StudioX4.catalog_busy?
    panel = Object.new
    updater = Struct.new(:state).new({ phase: 'available' })
    work_active = true
    updater.instance_variable_set(:@busy, -> { work_active })
    panel.instance_variable_set(:@updater, updater)
    renderer.instance_variable_set(:@panel, panel)
    assert StudioX4.catalog_busy?
    work_active = false
    refute StudioX4.catalog_busy?

    %w[downloading installing installed].each do |phase|
      updater.state[:phase] = phase
      assert StudioX4.catalog_busy?, phase
    end

    StudioX4.register_catalog_busy('renderer') { false }
    refute StudioX4.catalog_busy?
  end

  def test_legacy_material_id_capture_blocks_installation_without_the_renderer_panel
    install_legacy_provider
    renderer = StudioX4.const_set(:OpenAIRender, Module.new)
    inspector = Object.new
    renderer.instance_variable_set(:@material_id_inspector, inspector)
    load SOURCE

    refute StudioX4.catalog_busy?
    inspector.instance_variable_set(:@work, Object.new)
    assert StudioX4.catalog_busy?
    inspector.instance_variable_set(:@work, nil)
    refute StudioX4.catalog_busy?

    inspector.instance_variable_set(:@work, Object.new)
    StudioX4.register_catalog_busy('renderer') { false }
    refute StudioX4.catalog_busy?
  end

  def test_modeling_command_defers_only_the_locked_product
    load SOURCE
    StudioX4.stub(:catalog_install_locked?, ->(id) { id == 'shell' }) do
      called = false
      StudioX4.with_catalog_modeling_command('shell') { called = true }
      refute called
      assert_match(/重新啟動 SketchUp/, @errors.last)

      result = StudioX4.with_catalog_modeling_command('slicer') do
        assert StudioX4.modeling_update_busy?
        :ok
      end
      assert_equal :ok, result
      refute StudioX4.modeling_update_busy?
    end
  end

  def test_current_and_legacy_native_guards_honor_the_current_panel_install_lock
    StudioX4.define_singleton_method(:catalog_install_locked?) { |_id| false }
    load SOURCE
    console = stub_catalog_panel
    console.define_singleton_method(:install_locked?) { |id| id == 'shell' }
    v4 = stub_catalog_panel(:ExtensionCatalogV4)
    v4.define_singleton_method(:install_locked?) { |id| id == 'tubes' }
    assert StudioX4.plugins_install_locked?('shell')
    assert StudioX4.catalog_install_locked?('shell')
    assert StudioX4.plugins_install_locked?('tubes')
    refute StudioX4.plugins_install_locked?('slicer')
    assert_equal [v4], StudioX4.legacy_plugins_panels(include_v4: true)
    assert_empty StudioX4.legacy_plugins_panels
    outcomes = []
    StudioX4.with_plugins_modeling_command('shell') { outcomes << :should_not_run }
    StudioX4.with_catalog_modeling_command('shell') { outcomes << :should_not_run }
    assert_empty outcomes
    StudioX4.with_plugins_modeling_command('slicer') do
      assert StudioX4.modeling_update_busy?
      outcomes << :slicer
    end
    assert_equal [:slicer], outcomes
    refute StudioX4.modeling_update_busy?
  end

  def test_newer_registry_and_verified_loaders_wait_for_reload
    load SOURCE
    @tools << ['X4線轉管系統', '1.3.0']
    tools = @tools
    StudioX4.define_singleton_method(:tools) { tools }
    mod = StudioX4.const_set(:Tubes, Module.new)
    mod.const_set(:TOOLNAME, 'X4線轉管系統')
    mod.const_set(:VERSION, '1.3.0')
    entries = [
      Extension.new('X4線轉管系統', '1.3.1', 'studiox4_tubes.rb', true, true),
      Extension.new('X4 Bezier Line', '1.0.1', 'x4_bezier_line.rb', true, true),
      Extension.new('StudioX4 OpenAI Render', '3.9', 'studiox4_openai_render.rb', true, true),
      Extension.new('X4 Slicer', '1.1.0', 'x4_slicer.rb', false, false)
    ]
    with_inventory(entries) do |plugins|
      File.write(File.join(plugins, 'x4_bezier_line.rb'), "VERSION = '1.0.2'.freeze\nextension.version = VERSION\n")
      File.write(File.join(plugins, 'studiox4_openai_render.rb'), "extension.version = '3.10'\n")
      File.write(File.join(plugins, 'x4_slicer.rb'), "extension.version = '1.2.0'\n")

      state = StudioX4::ExtensionConsole::Inventory.read
      assert_equal({ presence: 'unloaded', version: '1.3.1' }, state.fetch('tubes'))
      assert_equal({ presence: 'unloaded', version: '1.0.2' }, state.fetch('bezier_line'))
      assert_equal({ presence: 'unloaded', version: '3.10' }, state.fetch('renderer'))
      assert_equal 'disabled', state.fetch('slicer')[:presence]

      entries.first.version = '1.2.0'
      state = StudioX4::ExtensionConsole::Inventory.read
      assert_equal({ presence: 'loaded', version: '1.3.0' }, state.fetch('tubes'))
    end
  end

  def test_canceled_stale_install_after_plain_loader_is_replaced_mid_download
    load SOURCE
    installed = Extension.new('X4 Shell', '1.0.0', 'x4_shell.rb', true, true)
    with_inventory([installed]) do |plugins|
      loader = File.join(plugins, 'x4_shell.rb')
      File.write(loader, "extension.version = '1.0.0'\n")
      catalog = StudioX4::ExtensionConsole
      service = catalog::Service.new(inventory: catalog::Inventory.method(:read),
                                     busy: -> { false }, publish: -> {})
      requests = []
      http = Object.new
      http.define_singleton_method(:fetch) { |url, _size, kind, &callback| requests << [url, kind, callback] }
      service.instance_variable_set(:@http, http)
      native_writes = []
      Sketchup.define_singleton_method(:install_from_archive) { |path, _permission| native_writes << path; true }
      bytes = 'archive fixture'.b
      repository = 'lynchcheng-Assistant01/studiox4-sketchup-tools'
      catalog_index = JSON.generate('schema' => 1, 'releases' => {
        'lynchcheng-Assistant01/studiox4-face-tiles' => {
          'tag_name' => 'v1.12.1', 'draft' => false, 'prerelease' => false, 'assets' => []
        },
        'lynchcheng-Assistant01/studiox4-render-downloads' => {
          'tag_name' => 'v3.10', 'draft' => false, 'prerelease' => false, 'assets' => []
        },
        repository => { 'tag_name' => 'v2026.12.3', 'draft' => false, 'prerelease' => false, 'assets' => [{
          'name' => 'x4-shell-v1.0.1.rbz', 'state' => 'uploaded', 'size' => bytes.bytesize,
          'browser_download_url' => "https://github.com/#{repository}/releases/download/v2026.12.3/x4-shell-v1.0.1.rbz",
          'digest' => "sha256:#{Digest::SHA256.hexdigest(bytes)}"
        }] }
      })

      assert service.check
      assert_equal 1, requests.length
      url, kind, complete = requests.first
      assert_equal :catalog, kind
      assert url.end_with?('/console-v2.json')
      complete.call(nil, 'Versioned catalog unavailable')
      assert_equal 2, requests.length
      url, kind, complete = requests.last
      assert_equal :catalog, kind
      assert url.end_with?('/releases.json')
      complete.call(catalog_index, nil)
      assert service.install('shell', 'update')
      _url, kind, complete = requests.last
      assert_equal :asset, kind
      File.write(loader, "extension.version = '1.0.2'\n")
      complete.call(bytes, nil)

      assert_empty native_writes
      row = service.state[:rows].find { |entry| entry[:id] == 'shell' }
      assert_equal %w[unloaded 1.0.2 idle], row.values_at(:presence, :installed, :phase)
      refute service.install('shell', 'update')
    end
  end

  def test_renderer_busy_probe_is_combined_with_modeling_busy_state
    load SOURCE
    renderer_busy = true
    StudioX4.register_catalog_busy('renderer') { renderer_busy }
    assert StudioX4.catalog_busy?
    refute StudioX4.modeling_update_busy?
    renderer_busy = false
    refute StudioX4.catalog_busy?
    StudioX4.with_modeling_command { assert StudioX4.catalog_busy? }
    StudioX4.register_catalog_busy('renderer') { raise 'could not read renderer state' }
    assert StudioX4.catalog_busy?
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
