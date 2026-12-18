import MentionTypeahead from "controllers/mention_typeahead_controller"

// "#Label" suggestions in the add-card composer (Trello). Same behaviour as
// the @mention typeahead, triggered by "#"; its candidates (label names, or
// the colour for unnamed labels) arrive through the inherited members value.
// CardsController#create applies the chosen labels and strips the tokens.
export default class extends MentionTypeahead {
  static values = { members: Array, trigger: { type: String, default: "#" } }
}
