<?php

declare(strict_types=1);

namespace App;

final class SendReminders
{
    public function __construct(
        private readonly TicketRepository $tickets,
        private readonly Mailer $mailer,
        private readonly ReminderPolicy $policy,
    ) {
    }

    public function run(\DateTimeImmutable $now): int
    {
        $sent = 0;
        foreach ($this->tickets->all() as $ticket) {
            if (!$this->policy->needsReminder($ticket, $now)) {
                continue;
            }

            $this->mailer->send($ticket->agentEmail, 'Waiting for you: ' . $ticket->title);
            $ticket->remindedAt = $now;
            $this->tickets->save($ticket);
            ++$sent;
        }

        return $sent;
    }
}
