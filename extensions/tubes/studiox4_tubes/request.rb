# © 2026 StudioX4 乘四建築師事務所

module StudioX4
  module Tubes
    # Centreline positions belong to one model and edit path. A native dialog
    # can let another tool change that context before we write the result.
    class ConversionRequest < Sketchup::ModelObserver
      attr_reader :selection

      def initialize(model, selection = [], watch_selection: false)
        @model = model
        @selection = selection.to_a.dup.freeze
        @path = Array(model.active_path)
        @transform = model.edit_transform.to_a
        @selected_ids = selection_ids(@selection) if watch_selection
        @changed = false
      end

      def watch
        @watching = @model.add_observer(self)
        raise GeometryError, 'SketchUp 無法確認選取的模型狀態。請重新開始。' unless @watching
      end

      def release
        return unless @watching
        return if @model.respond_to?(:valid?) && !@model.valid?

        @model.remove_observer(self)
      end

      def onTransactionCommit(_model)
        @changed = true
      end
      alias onTransactionAbort onTransactionCommit
      alias onTransactionUndo onTransactionCommit
      alias onTransactionRedo onTransactionCommit
      alias onActivePathChanged onTransactionCommit

      def check!
        unless !@changed && Sketchup.active_model == @model &&
               Array(@model.active_path) == @path && @model.edit_transform.to_a == @transform
          raise GeometryError, '模型或編輯內容已變更。請重新選取中心線。'
        end
        if @selected_ids && selection_ids(@model.selection) != @selected_ids
          raise GeometryError, '選取已變更。請重新開啟線轉管。'
        end
      end

      def check_sources!
        check!
        parent = @model.active_entities.parent
        @selection.each do |entity|
          case entity
          when Sketchup::Edge, Sketchup::Group, Sketchup::ComponentInstance
            unless entity.valid? && entity.parent == parent
              raise GeometryError, '選取的中心線已失效或位於其他編輯層級。請重新選取。'
            end
          end
        end

        @path.each do |instance|
          definition = instance.definition
          count = if definition.respond_to?(:count_used_instances)
                    definition.count_used_instances
                  else
                    definition.instances.length
                  end
          next if count <= 1

          raise GeometryError, "「#{definition.name}」是共用元件。請先將共用的編輯層級設為唯一，再轉換中心線。"
        end
      end

      private

      def selection_ids(entities)
        entities.each_with_object({}) do |entity, ids|
          ids[entity.entityID] = true if entity.valid?
        end
      end
    end
  end
end
