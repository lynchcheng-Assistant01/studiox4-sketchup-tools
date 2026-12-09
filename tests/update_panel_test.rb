require 'minitest/autorun'
require 'json'
require 'minitest/mock'
require_relative '../extensions/tubes/studiox4_tubes/update_service'

module UI
  def self.start_timer(*_args)
    # Native menus are covered by update_entry_test.rb.
  end

  class HtmlDialog
    STYLE_DIALOG = :dialog

    attr_reader :html, :scripts, :front_count, :options

    def initialize(options)
      @options = options
      @callbacks = {}
      @scripts = []
      @front_count = 0
    end

    def set_html(html)
      @html = html
    end

    def add_action_callback(name, &callback)
      @callbacks[name] = callback
    end

    def set_on_closed(&callback)
      @closed = callback
    end

    def execute_script(script)
      @scripts << script
    end

    def show
      @visible = true
    end

    def visible?
      @visible == true
    end

    def bring_to_front
      @front_count += 1
    end

    def close
      @visible = false
      @closed.call
    end

    def fire(name, *args)
      @callbacks.fetch(name).call(nil, *args)
    end

    def message
      arg = @scripts.last.match(/\.receive\((.+)\);\z/).captures.first
      JSON.parse(JSON.parse(arg), symbolize_names: true)
    end
  end
end

module StudioX4
  def self.inventory_fixture
    {
      'face_tiles' => { presence: 'missing', version: nil },
      'fillet' => { presence: 'missing', version: nil },
      'louvres' => { presence: 'missing', version: nil },
      'tubes' => { presence: 'loaded', version: '1.4.0' }
    }
  end

  def self.catalog_busy?
    false
  end

  module ExtensionConsole
    class PanelServiceDouble
      attr_reader :checks, :actions, :inventory, :busy, :warehouse
      attr_accessor :check_error, :install_error

      def initialize(busy:, warehouse:, publish:, inventory: -> { Inventory.read })
        @inventory = inventory
        @busy = busy
        @warehouse = warehouse
        @publish = publish
        @checks = 0
        @actions = []
        rows = inventory.call.map do |id, item|
          { id: id, name: id, installed: item[:version], presence: item[:presence], phase: 'idle' }
        end
        @state = { rows: rows, checking: false, installing: false }
      end

      def state
        @state
      end

      def install_locked?(id)
        row = @state[:rows].find { |entry| entry[:id] == id }
        row && %w[installing installed].include?(row[:phase])
      end

      def check
        @checks += 1
        raise @check_error if @check_error

        emit(@state.merge(checking: true))
        true
      end

      def install(id, intent)
        @actions << [id, intent]
        raise @install_error if @install_error

        emit(@state.merge(installing: true))
        true
      end

      def install_batch(ids)
        @actions << ['batch', ids]
        emit(@state.merge(batch: { phase: 'running', pending: ids, installed: [], failed: [] }))
        true
      end

      def resume_batch
        @actions << ['resume']
        emit(@state.merge(batch: @state[:batch].merge(phase: 'running')))
        true
      end

      def retry_batch
        @actions << ['retry']
        emit(@state.merge(batch: @state[:batch].merge(phase: 'running', pending: @state[:batch][:failed])))
        true
      end

      def emit(state)
        @state = state
        @publish.call
        state
      end
    end
  end
end

require_relative '../extensions/tubes/studiox4_tubes/update_entry'
require_relative '../extensions/tubes/studiox4_tubes/update_panel'

class UpdatePanelTest < Minitest::Test
  PANEL = StudioX4::ExtensionConsole::Panel

  def run
    factory = lambda do |*args, **keys|
      options = keys.empty? ? args.first : keys
      StudioX4::ExtensionConsole::PanelServiceDouble.new(**options)
    end
    StudioX4::ExtensionConsole::Inventory.stub(:read, StudioX4.inventory_fixture) do
      StudioX4::ExtensionConsole::Service.stub(:new, factory) { super }
    end
  end

  def setup
    PANEL.instance_variables.each { |name| PANEL.remove_instance_variable(name) }
    StudioX4.remove_instance_variable(:@plugins_actions) if StudioX4.instance_variable_defined?(:@plugins_actions)
  end

  def test_keeps_an_active_v2_installer_visible_and_then_takes_over_the_dialog
    legacy = StudioX4.const_set(:ModelingUpdatesV2, Module.new)
    legacy_panel = legacy.const_set(:Panel, Module.new)
    dialog = UI::HtmlDialog.new({})
    legacy_service = Struct.new(:state).new({ installing: true })
    legacy_panel.instance_variable_set(:@service, legacy_service)
    legacy_panel.define_singleton_method(:dialog) { dialog }
    dialog.set_on_closed {}
    dialog.show

    assert_same dialog, PANEL.show
    assert_equal 1, dialog.front_count
    assert_nil PANEL.dialog

    legacy_service.state[:installing] = false
    assert_same PANEL.show, PANEL.dialog
    refute dialog.visible?
  ensure
    StudioX4.send(:remove_const, :ModelingUpdatesV2) if legacy
  end

  def test_takes_over_the_v4_dialog_without_using_its_callbacks
    legacy = StudioX4.const_set(:ExtensionCatalogV4, Module.new)
    legacy_panel = legacy.const_set(:Panel, Module.new)
    old = UI::HtmlDialog.new({})
    old.set_on_closed {}
    old.add_action_callback('update_panel_ready') { flunk 'V4 callback ran from the Console' }
    old.show
    legacy_panel.define_singleton_method(:dialog) { old }
    legacy_panel.define_singleton_method(:install_locked?) { |_id| false }

    dialog = PANEL.show
    refute old.visible?
    refute_same old, dialog
    assert_equal 'StudioX4 主控台 Console', dialog.options[:dialog_title]
    dialog.fire('console_ready')
    assert_equal 1, service.checks
    assert_empty old.scripts
    assert_equal true, dialog.message[:checking]
  ensure
    StudioX4.send(:remove_const, :ExtensionCatalogV4) if legacy
  end

  def service
    PANEL.instance_variable_get(:@service)
  end

  def test_shows_one_dialog_and_checks_after_ready
    dialog = PANEL.show
    assert_same dialog, PANEL.dialog
    assert_same dialog, PANEL.show
    assert_equal 1, dialog.front_count
    assert_empty dialog.scripts
    dialog.fire('console_check_updates')
    assert_empty dialog.scripts

    dialog.fire('console_ready')
    assert_equal 1, service.checks
    assert_equal StudioX4.inventory_fixture, service.inventory.call
    assert_equal %w[missing missing missing loaded], dialog.message[:rows].map { |row| row[:presence] }
    assert_equal false, service.busy.call
    assert_equal true, dialog.message[:checking]
    dialog.fire('console_ready')
    assert_equal 1, service.checks
  end

  def test_reopens_with_same_service_and_ignores_stale_callbacks
    old = PANEL.show
    old.fire('console_ready')
    current_service = service
    old.close

    open = PANEL.show
    refute_same old, open
    assert_empty open.scripts
    row = { id: 'louvres', name: '格柵／百葉', installed: nil, version: '2.4.0',
            presence: 'missing', phase: 'installable', message: '', notes: "<img src=x>\u2028繁中" }
    current_service.emit(rows: [row], checking: false, installing: false)
    assert_empty open.scripts
    old.fire('console_ready')
    old.fire('console_check_updates')
    old.fire('console_install_update', 'louvres', 'install')
    old.fire('console_install_update', 'tubes', 'update')
    old.close
    assert_empty open.scripts
    assert_same open, PANEL.dialog
    assert_equal 1, current_service.checks
    assert_empty current_service.actions

    open.fire('console_ready')
    assert_same current_service, service
    assert_equal 1, current_service.checks
    assert_equal row[:notes], open.message[:rows].first[:notes]
    refute_includes open.scripts.last, "\u2028"
    open.fire('console_install_update', 'louvres', 'install')
    assert_equal [['louvres', 'install']], current_service.actions
    assert_equal true, open.message[:installing]
    open.close
    current_service.emit(rows: [row.merge(phase: 'installed', presence: 'unloaded', installed: '2.4.0')],
                         checking: false, installing: false)
    PANEL.show.tap do |reopened|
      reopened.fire('console_ready')
      assert_equal true, reopened.message[:restart_required]
      assert_equal 'installed', reopened.message[:rows].first[:phase]
    end
  end

  def test_only_explicit_known_intents_reach_service
    dialog = PANEL.show
    dialog.fire('console_ready')
    dialog.fire('console_install_update', 'tubes')
    dialog.fire('console_install_update', 'tubes', :update)
    dialog.fire('console_install_update', 'tubes', 'replace')
    dialog.fire('console_install_update', '', 'install')
    dialog.fire('console_install_update', 'other_product', 'install')
    assert_empty service.actions

    dialog.fire('console_install_update', 'tubes', 'update')
    assert_equal [['tubes', 'update']], service.actions
    service.install_error = '裝置離線'
    dialog.fire('console_install_update', 'face_tiles', 'install')
    assert_equal [%w[tubes update], %w[face_tiles install]], service.actions
    assert_includes dialog.message[:panel_error], '無法安裝外掛'
    assert_includes dialog.message[:panel_error], '裝置離線'
  end

  def test_launch_dispatches_only_the_registered_action_for_a_loaded_product
    calls = []
    StudioX4.register_plugin_action('tubes', 'launch', '啟動線轉管') { calls << :tubes }
    StudioX4.register_plugin_action('face_tiles', 'launch', '啟動面磁磚') { calls << :tiles }
    dialog = PANEL.show
    dialog.fire('console_launch_plugin', 'tubes', 'launch')
    dialog.fire('console_ready')
    dialog.fire('console_launch_plugin', 'tiles', 'launch')
    dialog.fire('console_launch_plugin', 'tubes', 'inspect')
    dialog.fire('console_launch_plugin', 'tubes', :launch)
    dialog.fire('console_launch_plugin', 'face_tiles', 'launch')
    assert_empty calls
    assert dialog.visible?
    rows = dialog.message.fetch(:rows).to_h { |row| [row.fetch(:id), row] }
    assert_equal [['launch', '啟動線轉管']], rows.fetch('tubes').fetch(:actions)
    assert_empty rows.fetch('face_tiles').fetch(:actions)

    dialog.fire('console_launch_plugin', 'tubes', 'launch')
    refute dialog.visible?
    assert_equal [:tubes], calls
    dialog.fire('console_launch_plugin', 'tubes', 'launch')
    assert_equal [:tubes], calls
    assert_empty service.actions
  end

  def test_stale_launch_is_rejected_during_install_or_if_disabled_or_pending_restart
    calls = []
    StudioX4.register_plugin_action('tubes', 'launch', '啟動線轉管') { calls << :tubes }
    dialog = PANEL.show
    dialog.fire('console_ready')
    loaded = { id: 'tubes', presence: 'loaded', phase: 'current' }
    cases = [
      [loaded, true],
      [loaded.merge(presence: 'disabled'), false],
      [loaded.merge(phase: 'installed'), false]
    ]
    cases.each do |row, installing|
      service.emit(rows: [row], checking: false, installing: installing)
      dialog.fire('console_launch_plugin', 'tubes', 'launch')
      assert dialog.visible?
    end
    assert_empty calls
    assert_empty dialog.message.fetch(:rows).first.fetch(:actions)
    assert dialog.message[:restart_required]
    dialog.fire('console_install_update', 'tubes', 'update')
    assert_empty service.actions
  end

  def test_retries_after_service_error
    dialog = PANEL.show
    dialog.fire('console_ready')
    service.check_error = '網路逾時'
    dialog.fire('console_check_updates')
    assert_includes dialog.message.fetch(:panel_error), '網路逾時'

    service.check_error = nil
    dialog.fire('console_check_updates')
    assert_nil dialog.message[:panel_error]
    assert_equal 3, service.checks
  end

  def test_batch_actions_pass_the_selection_and_follow_service_state
    dialog = PANEL.show
    dialog.fire('console_ready')
    missing = { id: 'new_tool', name: '新增工具', purpose: '製作示意', presence: 'missing', phase: 'installable' }
    service.emit(rows: [missing], checking: false, installing: false)
    dialog.fire('console_install_batch', '["new_tool"]')
    assert_equal [['batch', ['new_tool']]], service.actions
    assert_equal ['new_tool'], dialog.message.dig(:batch, :pending)
    assert_equal '製作示意', dialog.message[:rows].first[:purpose]

    service.emit(service.state.merge(batch: { phase: 'paused', pending: ['new_tool'], installed: [], failed: [] }))
    dialog.fire('console_resume_batch')
    assert_equal ['resume'], service.actions.last
    assert_equal 'running', dialog.message.dig(:batch, :phase)

    service.emit(service.state.merge(batch: { phase: 'finished', pending: [], installed: [], failed: ['new_tool'] }))
    dialog.fire('console_retry_batch')
    assert_equal ['retry'], service.actions.last
    assert_equal ['new_tool'], dialog.message.dig(:batch, :pending)
  end

  def test_closed_dialog_and_empty_or_malformed_selections_do_not_start_a_batch
    closed = PANEL.show
    closed.fire('console_ready')
    closed.close
    dialog = PANEL.show
    dialog.fire('console_ready')

    closed.fire('console_install_batch', '["face_tiles"]')
    closed.fire('console_resume_batch')
    closed.fire('console_retry_batch')
    dialog.fire('console_install_batch', '[]')
    dialog.fire('console_install_batch', '[false]')
    dialog.fire('console_install_batch', '{broken')
    assert_empty service.actions
    assert_includes dialog.message.fetch(:panel_error), '無法安裝所選外掛'
  end

  def test_an_already_open_dialog_blocks_install_actions_when_warehouse_appears
    shop_loaded = false
    StudioX4.stub(:warehouse_plugins_catalog?, -> { shop_loaded }) do
      dialog = PANEL.show
      dialog.fire('console_ready')
      shop_loaded = true
      PANEL.refresh
      assert_equal true, dialog.message[:warehouse]
      dialog.fire('console_install_update', 'tubes', 'update')
      dialog.fire('console_install_batch', '["face_tiles"]')
      dialog.fire('console_resume_batch')
      dialog.fire('console_retry_batch')
      assert_empty service.actions
      assert_equal true, dialog.message[:warehouse]
    end
  end
end
