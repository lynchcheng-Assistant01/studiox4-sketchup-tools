require 'minitest/autorun'
require 'json'
require 'minitest/mock'
require_relative '../extensions/tubes/studiox4_tubes/update_service'

module UI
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
  def self.modeling_update_versions
    { 'tubes' => '1.4.0' }
  end

  def self.modeling_update_busy?
    false
  end

  module ModelingUpdatesV1
    class PanelServiceDouble
      attr_reader :checks, :install_ids, :installed, :busy
      attr_accessor :check_error

      def initialize(installed:, busy:, publish:)
        @installed = installed
        @busy = busy
        @publish = publish
        @checks = 0
        @install_ids = []
        @state = { rows: installed.call.map { |id, version| { id: id, name: '線轉管', installed: version } },
                   checking: false, installing: nil }
      end

      def state
        @state
      end

      def check
        @checks += 1
        raise @check_error if @check_error

        emit(@state.merge(checking: true))
      end

      def install(id)
        @install_ids << id
        emit(@state.merge(installing: id))
      end

      def emit(state)
        @state = state
        @publish.call(state)
        state
      end
    end
  end
end

require_relative '../extensions/tubes/studiox4_tubes/update_panel'

class UpdatePanelTest < Minitest::Test
  PANEL = StudioX4::ModelingUpdatesV1::Panel

  def run
    factory = lambda do |*args, **keys|
      options = keys.empty? ? args.first : keys
      StudioX4::ModelingUpdatesV1::PanelServiceDouble.new(**options)
    end
    StudioX4::ModelingUpdatesV1::Service.stub(:new, factory) { super }
  end

  def setup
    PANEL.instance_variables.each { |name| PANEL.remove_instance_variable(name) }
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
    dialog.fire('check_updates')
    assert_empty dialog.scripts

    dialog.fire('update_panel_ready')
    assert_equal 1, service.checks
    assert_equal({ 'tubes' => '1.4.0' }, service.installed.call)
    assert_equal false, service.busy.call
    assert_equal true, dialog.message[:checking]
    dialog.fire('update_panel_ready')
    assert_equal 1, service.checks
  end

  def test_reopens_with_same_service_and_ignores_stale_callbacks
    old = PANEL.show
    old.fire('update_panel_ready')
    current_service = service
    old.close

    open = PANEL.show
    refute_same old, open
    assert_empty open.scripts
    row = { id: 'tubes', name: '線轉管', installed: '1.4.0', version: '1.5.0',
            phase: :available, message: '', notes: "<img src=x>\u2028繁中" }
    current_service.emit(rows: [row], checking: false, installing: nil)
    assert_empty open.scripts
    old.fire('update_panel_ready')
    old.fire('check_updates')
    old.fire('install_update', 'tubes')
    old.close
    assert_empty open.scripts
    assert_same open, PANEL.dialog
    assert_equal 1, current_service.checks
    assert_empty current_service.install_ids

    open.fire('update_panel_ready')
    assert_same current_service, service
    assert_equal 1, current_service.checks
    assert_equal row[:notes], open.message[:rows].first[:notes]
    refute_includes open.scripts.last, "\u2028"
    open.fire('install_update', 'tubes')
    assert_equal ['tubes'], current_service.install_ids
    assert_equal 'tubes', open.message[:installing]
  end

  def test_retries_after_service_error
    dialog = PANEL.show
    dialog.fire('update_panel_ready')
    service.check_error = '網路逾時'
    dialog.fire('check_updates')
    assert_includes dialog.message.fetch(:panel_error), '網路逾時'

    service.check_error = nil
    dialog.fire('check_updates')
    assert_nil dialog.message[:panel_error]
    assert_equal 3, service.checks
  end
end
