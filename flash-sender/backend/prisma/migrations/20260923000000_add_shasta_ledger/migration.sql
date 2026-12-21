CREATE TABLE `tron_transfers` (
    `clientRef` VARCHAR(36) NOT NULL,
    `clientId` VARCHAR(191) NOT NULL,
    `networkKey` VARCHAR(32) NOT NULL,
    `assetId` VARCHAR(191) NOT NULL,
    `symbol` VARCHAR(191) NOT NULL,
    `decimals` INTEGER NOT NULL,
    `contract` VARCHAR(34) NULL,
    `sender` VARCHAR(34) NOT NULL,
    `recipient` VARCHAR(34) NOT NULL,
    `amountRaw` VARCHAR(191) NOT NULL,
    `feeCapRaw` VARCHAR(191) NOT NULL,
    `status` VARCHAR(20) NOT NULL,
    `txId` VARCHAR(64) NULL,
    `feeRaw` VARCHAR(191) NULL,
    `expiresAt` DATETIME(3) NOT NULL,
    `createdAt` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    `claimedAt` DATETIME(3) NULL,
    `confirmedAt` DATETIME(3) NULL,
    PRIMARY KEY (`clientRef`),
    UNIQUE INDEX `tron_transfers_networkKey_txId_key` (`networkKey`, `txId`),
    INDEX `tron_transfers_clientId_claimedAt_idx` (`clientId`, `claimedAt`),
    INDEX `tron_transfers_status_expiresAt_idx` (`status`, `expiresAt`)
) DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;

CREATE TABLE `tron_send_gates` (
    `networkKey` VARCHAR(32) NOT NULL,
    `revision` INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (`networkKey`)
) DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_bin;

INSERT INTO `tron_send_gates` (`networkKey`) VALUES ('tron-shasta');
