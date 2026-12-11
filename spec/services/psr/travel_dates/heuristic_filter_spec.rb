require 'rails_helper'

RSpec.describe Psr::TravelDates::HeuristicFilter do
  describe '.match?' do
    it 'matches concrete Portuguese date, travel movement, duration, and holiday cues' do
      matching_samples = [
        'Chegamos dia 24/12 e voltamos 31/12',
        'Vou estar em Porto Seguro em janeiro',
        'Chego na sexta que vem',
        'Qual o horário de embarque para Trancoso?',
        'Nosso retorno é no domingo',
        'Vamos ficar 7 dias aí',
        'Quero reservar 5 noites no réveillon',
        'Pacote para o carnaval com a família',
        'Preciso remarcar o passeio do dia 15',
        'Feriado de março em Arraial'
      ]

      matching_samples.each do |sample|
        expect(described_class.match?(sample)).to be(true), "expected '#{sample}' to match"
      end
    end

    it 'rejects greetings, blank strings, and generic tour inquiries without date cues' do
      non_matching_samples = [
        nil,
        '',
        '   ',
        'Oi, tudo bem?',
        'Bom dia! Qual o valor do passeio de lancha?',
        'Quero ver opções à beira mar em Trancoso',
        'Obrigado pelas informações!'
      ]

      non_matching_samples.each do |sample|
        expect(described_class.match?(sample)).to be(false), "expected '#{sample.inspect}' not to match"
      end
    end
  end
end
