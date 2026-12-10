# frozen_string_literal: true

require "prism"

module PbtSorbet
  module Testing
    # Collects constant references from a Prism parse result, for the boundary test.
    module PrismRefs
      module_function

      # "Pbt.integer" for calls with a Pbt receiver, "Pbt::Sample"/"RSpec" for constants.
      def constant_references(parse_result)
        refs = []
        walk(parse_result.value, refs)
        refs.uniq
      end

      def pbt_refs(refs)
        refs.grep(/\APbt\b/)
      end

      def walk(node, refs)
        case node
        when Prism::CallNode
          root = path_name(node.receiver)
          if root&.match?(/\APbt\b/)
            refs << "#{root}.#{node.name}"
            # receiver constant is folded into the call ref; walk the rest only
            (node.compact_child_nodes - [node.receiver]).each { |c| walk(c, refs) }
            return
          end
        when Prism::ConstantPathNode, Prism::ConstantReadNode
          refs << path_name(node)
          return # children of a path are already folded into the name
        end
        node.compact_child_nodes.each { |c| walk(c, refs) }
      end

      def path_name(node)
        case node
        when Prism::ConstantReadNode then node.name.to_s
        when Prism::ConstantPathNode
          parent = node.parent && path_name(node.parent)
          parent ? "#{parent}::#{node.name}" : node.name.to_s
        end
      end
    end
  end
end
