# Stands in for every model provider: no spec sends anything off this machine. Records what would have been
# asked and answers `text`, or raises `error` (`failures` times, then answers).
class ModelRecorder < Vintage::Invariants::Client
  record Asked, chosen : Vintage::Invariants::Config::Chosen, prompt : Vintage::Invariants::Prompt

  class_property text : String = %({"summary": "Nothing notable.", "findings": []})
  class_property error : Exception? = nil
  class_property failures : Int32 = Int32::MAX
  # Runs while the provider "thinks": what happens to the review in the meantime.
  class_property meanwhile : Proc(Nil)? = nil
  class_getter asked = [] of Asked

  def self.reset : Nil
    @@text = %({"summary": "Nothing notable.", "findings": []})
    @@error = nil
    @@failures = Int32::MAX
    @@meanwhile = nil
    asked.clear
    Vintage::Invariants.client = new
    Vintage::Invariants.pause = ->(_attempt : Int32) { nil }
  end

  def ask(chosen : Vintage::Invariants::Config::Chosen, prompt : Vintage::Invariants::Prompt) : Vintage::Invariants::Answer
    ModelRecorder.asked << Asked.new(chosen, prompt)
    if (error = ModelRecorder.error) && ModelRecorder.asked.size <= ModelRecorder.failures
      raise error
    end
    ModelRecorder.meanwhile.try do |change|
      ModelRecorder.meanwhile = nil
      change.call
    end
    Vintage::Invariants::Answer.new(ModelRecorder.text, "recorded-model", 1200, 80)
  end
end

Spec.before_each { ModelRecorder.reset }
