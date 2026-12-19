<?php

declare(strict_types=1);

namespace App;

interface TicketRepository
{
    /** @return iterable<Ticket> */
    public function all(): iterable;

    public function save(Ticket $ticket): void;
}
