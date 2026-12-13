require 'rails_helper'

RSpec.describe Psr::TravelDates::HeuristicFilter do
  describe '.match?' do
    it 'matches explicit numeric dates, day-month expressions, and explicit days' do
      matching_samples = [
        'Chegamos dia 24/12 e voltamos 31/12',
        'Reserva para 2026-12-24',
        'Chegada 10-07 e volta 15-07-2026',
        'Vamos de 10.07 a 15.07.2026',
        'Chego 10/jul e volto 15 dez',
        'Estaremos aí 15 de julho',
        'Saída 01/jan e volta 5 de mar',
        'Chegamos 15 de março',
        'Preciso remarcar o passeio do dia 15',
        'Dias 10 e 15 em Trancoso'
      ]

      matching_samples.each do |sample|
        expect(described_class.match?(sample)).to be(true), "expected '#{sample}' to match"
      end
    end

    it 'matches day ranges, relative dates, and travel anchors paired with day numbers' do
      matching_samples = [
        'Vamos de 10 a 15',
        'Do 5 ao 12 em Porto Seguro',
        'Ficaremos 10 até 15 de agosto',
        'Entre 10 e 15 estaremos aí',
        'Entre os dias 8 e 14',
        'Chegamos amanhã',
        'Vou depois de amanhã',
        'Chego na sexta que vem',
        'Estaremos aí na próxima segunda',
        'Vamos nesse fim de semana',
        'Partimos neste fds',
        'Domingo agora estamos chegando',
        'Chego 15 e fico 5 noites',
        'Volto 22 pela manhã',
        'Check-in 10 no resort'
      ]

      matching_samples.each do |sample|
        expect(described_class.match?(sample)).to be(true), "expected '#{sample}' to match"
      end
    end

    it 'rejects false-positive idioms, vague periods, non-date ranges, and currency values' do
      non_matching_samples = [
        nil,
        '',
        '   ',
        'oi tudo bem?',
        'bate e volta em Arraial',
        'bate-e-volta em Arraial',
        'já volto',
        'vou dar uma volta',
        'de volta pra casa',
        'quando eu chegar em casa te chamo',
        'cheguei no escritório agora',
        'quero ir em julho',
        'tem passeio no carnaval?',
        'quero ficar 7 dias em julho',
        'somos 4 adultos',
        '2 a 4 pessoas',
        '10 a 15 minutos',
        '10 a 15 reais',
        'parcelo em 3 a 6x',
        'R$ 10.07',
        '120.50',
        'check-in 14:00',
        'chego em 5 minutos',
        'Preciso remarcar nossa viagem',
        'Obrigado pelas informações!'
      ]

      non_matching_samples.each do |sample|
        expect(described_class.match?(sample)).to be(false), "expected '#{sample.inspect}' not to match"
      end
    end
  end

  describe '.reschedule_match?' do
    it 'matches explicit Portuguese rescheduling cues with or without concrete dates' do
      reschedule_samples = [
        'Preciso remarcar nossa viagem',
        'Remarquei meu voo para dia 10/01',
        'Vamos reagendar a chegada',
        'Tivemos que adiar o passeio',
        'Conseguimos antecipar o embarque',
        'Quero alterar a data da chegada',
        'Trocamos as datas da viagem',
        'Segue a nova data do check-in'
      ]

      reschedule_samples.each do |sample|
        expect(described_class.reschedule_match?(sample)).to be(true), "expected '#{sample}' to match reschedule"
      end

      expect(described_class.match?('Preciso remarcar nossa viagem')).to be(false)
      expect(described_class.match?('Remarquei meu voo para dia 10/01')).to be(true)
    end

    it 'does not match ordinary date mentions or generic messages' do
      non_reschedule_samples = [
        nil,
        '',
        '   ',
        'Oi, tudo bem?',
        'Chegamos dia 24/12 e voltamos 31/12',
        'Vamos ficar 7 dias em Porto Seguro'
      ]

      non_reschedule_samples.each do |sample|
        expect(described_class.reschedule_match?(sample)).to be(false), "expected '#{sample.inspect}' not to match reschedule"
      end
    end
  end
end
