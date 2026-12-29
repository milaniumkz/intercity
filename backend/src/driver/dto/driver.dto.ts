import { IsString, IsNumber, IsOptional, IsBoolean, IsInt, Min, Max, IsISO8601, IsIn, IsUUID } from 'class-validator';
import { ApiProperty, ApiPropertyOptional, PickType } from '@nestjs/swagger';

export class CreateDriverProfileDto {
    @ApiPropertyOptional()
    @IsOptional()
    @IsString()
    fullName?: string;


    @IsOptional()
    @IsIn(['KZ', 'RU'])
    taxCountry?: string;
    @ApiProperty()
    @IsString()
    carModel: string;

    @ApiProperty()
    @IsString()
    carNumber: string;

    @ApiPropertyOptional()
    @IsOptional()
    @IsBoolean()
    acceptCityFixed?: boolean;

    @ApiPropertyOptional()
    @IsOptional()
    @IsBoolean()
    acceptCityAuction?: boolean;

    @ApiPropertyOptional()
    @IsOptional()
    @IsBoolean()
    acceptIntercity?: boolean;

    @ApiPropertyOptional()
    @IsOptional()
    @IsBoolean()
    acceptDelivery?: boolean;

    @ApiPropertyOptional()
    @IsOptional()
    @IsBoolean()
    acceptCargo?: boolean;

    @ApiPropertyOptional()
    @IsOptional()
    @IsBoolean()
    orderDiscoveryPush?: boolean;
}

export class UpdateDriverServiceModesDto extends PickType(CreateDriverProfileDto, ['acceptCityFixed', 'acceptCityAuction', 'acceptIntercity', 'acceptDelivery', 'acceptCargo', 'orderDiscoveryPush'] as const) {}

export class UpdateLocationDto {
    @ApiProperty()
    @IsNumber()
    @Min(-90)
    @Max(90)
    lat: number;

    @ApiProperty()
    @IsNumber()
    @Min(-180)
    @Max(180)
    lng: number;

    @ApiPropertyOptional()
    @IsOptional()
    @IsString()
    cityId?: string;
    @ApiPropertyOptional()
    @IsOptional()
    @IsNumber()
    @Min(0)
    @Max(10000)
    accuracy?: number;

    @ApiPropertyOptional()
    @IsOptional()
    @IsISO8601()
    sampledAt?: string;
}

export class SetOnlineDto {
    @ApiProperty()
    @IsBoolean()
    isOnline: boolean;

    @ApiPropertyOptional()
    @IsOptional()
    @IsString()
    cityId?: string;
}

export class DriverDocsUploadUrlDto {
    @ApiPropertyOptional({ description: 'Document type: selfie, techPassportFront, techPassportBack, driverLicense, passport' })
    @IsOptional()
    @IsString()
    docType?: string;

    @ApiPropertyOptional()
    @IsOptional()
    @IsString()
    fileName?: string;

    @ApiPropertyOptional()
    @IsOptional()
    @IsString()
    mimeType?: string;
}

export class CompleteDriverDocsDto {
    @ApiPropertyOptional()
    @IsOptional()
    @IsString()
    selfieUrl?: string;

    @ApiPropertyOptional()
    @IsOptional()
    @IsString()
    techPassportFrontUrl?: string;

    @ApiPropertyOptional()
    @IsOptional()
    @IsString()
    techPassportBackUrl?: string;

    @ApiPropertyOptional()
    @IsOptional()
    @IsString()
    driverLicenseUrl?: string;

    @ApiPropertyOptional()
    @IsOptional()
    @IsString()
    passportUrl?: string;
}

export class DriverIntercityRouteDto {
    @ApiProperty()
    @IsISO8601({}, {message:'Укажите дату и время отправления'})
    departureAt: string;

    @ApiProperty({example:300})
    @IsInt({message:'Не удалось определить часовой пояс отправления'})
    @Min(-720)
    @Max(840)
    departureOffsetMinutes: number;

    @ApiProperty()
    @IsString()
    fromCity: string;

    @ApiProperty()
    @IsString()
    toCity: string;

    @IsOptional()
    @IsNumber()
    @Min(-90)
    @Max(90)
    fromLat?: number;

    @IsOptional()
    @IsNumber()
    @Min(-180)
    @Max(180)
    fromLng?: number;

    @IsOptional()
    @IsNumber()
    @Min(-90)
    @Max(90)
    toLat?: number;

    @IsOptional()
    @IsNumber()
    @Min(-180)
    @Max(180)
    toLng?: number;

    @ApiPropertyOptional({ example: 4 })
    @IsOptional()
    @IsInt()
    @Min(1)
    seatsAvailable?: number;
}

export class PromoteDriverRouteDto {
    @IsUUID() requestKey: string;
    @IsNumber() @Min(.01) @Max(1000000) expectedPrice: number;
    @IsIn(['KZT','RUB']) currency: string;
}

export class DriverPaymentDetailsDto {
    @IsOptional()
    @IsString()
    kaspiPhone?: string;

    @IsOptional()
    @IsString()
    halykPhone?: string;

    @IsOptional()
    @IsString()
    tbankPhone?: string;

    @IsOptional()
    @IsString()
    sberPhone?: string;

    @IsOptional()
    @IsString()
    vtbPhone?: string;

    @IsOptional()
    @IsString()
    kaspiPayUrl?: string;
}
